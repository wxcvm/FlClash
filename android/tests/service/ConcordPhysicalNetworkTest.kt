package com.follow.clash.service

import java.net.Inet6Address
import java.net.InetAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit.SECONDS
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ConcordPhysicalNetworkTest {
    private data class Update(val dns: List<String>, val moved: Boolean)

    private fun ipv6(host: String, scope: Int = 0): Inet6Address =
        Inet6Address.getByAddress(null, InetAddress.getByName(host).address, scope)

    private fun Inet6Address.literal(): String = checkNotNull(hostAddress).substringBefore('%')

    @Test
    fun canonicalPhysicalIndexDeduplicatesLinkLocalDnsWithDifferentScopes() {
        val updates = mutableListOf<Update>()
        val names = mutableListOf<String>()
        val first = ipv6("fe80::53", 7)
        val duplicate = ipv6("fe80::53", 9)
        val v4 = InetAddress.getByName("192.0.2.53")
        val other = ipv6("2001:db8::53", 4)
        val observation = ConcordPhysicalNetwork<Int>(
            publish = { dns, moved -> updates.add(Update(dns, moved)) },
            interfaceIndex = { name -> names += name; 13 },
        )
        observation.available(1)
        observation.linkChanged(1, listOf(first, v4, duplicate, other), "wlan0")
        assertEquals(listOf("wlan0"), names)
        assertEquals(
            listOf(Update(listOf("[${first.literal()}%13]:53", "192.0.2.53:53", "[${other.literal()}]:53"), false)),
            updates,
        )
    }

    @Test
    fun existingNumericScopeIsKeptWhenInterfaceLookupFails() {
        val updates = mutableListOf<Update>()
        val address = ipv6("fe80::1", 19)
        val observation = ConcordPhysicalNetwork<Int>(
            publish = { dns, moved -> updates.add(Update(dns, moved)) },
            interfaceIndex = { null },
        )
        observation.available(1)
        observation.linkChanged(1, listOf(address, ipv6("fe80::2")), "unknown")
        assertEquals(listOf(Update(listOf("[${address.literal()}%19]:53"), false)), updates)
    }

    @Test
    fun zoneLessLinkLocalReceivesThePhysicalIndexButNeverLeavesWithoutScope() {
        val updates = mutableListOf<Update>()
        val address = ipv6("fe80::2")
        val observation = ConcordPhysicalNetwork<Int>(
            publish = { dns, moved -> updates.add(Update(dns, moved)) },
            interfaceIndex = { 25 },
        )
        observation.available(1)
        observation.linkChanged(1, listOf(address), null)
        observation.linkChanged(1, listOf(address), "rmnet_data0")
        assertEquals(
            listOf(Update(emptyList(), false), Update(listOf("[${address.literal()}%25]:53"), false)),
            updates,
        )
    }

    @Test
    fun onlyCurrentNetworkCanPublishAfterAHandOverAndIdenticalDnsStillSignalsMove() {
        val updates = mutableListOf<Update>()
        val address = InetAddress.getByName("192.0.2.2")
        val observation = ConcordPhysicalNetwork<Int>(publish = { dns, moved -> updates.add(Update(dns, moved)) })
        observation.available(1)
        observation.linkChanged(1, listOf(address), null)
        observation.linkChanged(1, listOf(address), null)
        observation.available(2)
        observation.lost(1)
        observation.linkChanged(1, emptyList(), null)
        observation.linkChanged(2, listOf(address), null)
        observation.lost(2)
        assertEquals(
            listOf(
                Update(listOf("192.0.2.2:53"), false),
                Update(listOf("192.0.2.2:53"), true),
                Update(emptyList(), false),
            ),
            updates,
        )
    }

    @Test
    fun rejectedEnqueueDoesNotMakeTheNextIdenticalDnsChangeARedundantUpdate() {
        var attempts = 0
        val observation = ConcordPhysicalNetwork<Int>(publish = { _, _ -> ++attempts > 1 })
        observation.available(1)
        repeat(3) { observation.linkChanged(1, emptyList(), null) }
        assertEquals(2, attempts)
    }

    @Test
    fun closeWaitsForAnInFlightPublishAndStopsAlreadyQueuedCallbacks() {
        val publishing = CountDownLatch(1)
        val unblock = CountDownLatch(1)
        val closing = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(2)
        var publishes = 0
        val observation = ConcordPhysicalNetwork<Int>(publish = { _, _ ->
            publishes++
            publishing.countDown()
            check(unblock.await(5, SECONDS))
            true
        })
        observation.available(1)
        try {
            val callback = pool.submit { observation.linkChanged(1, emptyList(), null) }
            assertTrue(publishing.await(5, SECONDS))
            val close = pool.submit {
                closing.countDown()
                observation.close()
            }
            assertTrue(closing.await(5, SECONDS))
            assertFalse(close.isDone)
            unblock.countDown()
            callback.get(5, SECONDS)
            close.get(5, SECONDS)
            observation.close()
            observation.lost(1)
            observation.available(2)
            observation.linkChanged(2, emptyList(), null)
            assertEquals(1, publishes)
        } finally {
            unblock.countDown()
            pool.shutdownNow()
        }
    }
}
