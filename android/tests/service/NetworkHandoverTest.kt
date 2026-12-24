package com.follow.clash.service

import java.net.InetAddress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NetworkHandoverTest {
    @Test
    fun `only temporary IPv6 hosts collapse to the same network prefix`() {
        fun key(ip: String, temporary: Boolean = true, prefix: Int = 64) =
            networkAddressKey(InetAddress.getByName(ip), prefix, temporary)
        assertEquals(key("2001:db8:1::1"), key("2001:db8:1::2"))
        assertTrue(key("2001:db8:1::1") != key("2001:db8:2::1"))
        assertTrue(key("2001:db8::1", false) != key("2001:db8::2", false))
        assertTrue(key("2001:db8::8000:0:0:1", true, 65) != key("2001:db8::1", true, 65))
        assertEquals("192.0.2.2/24", key("192.0.2.2", true, 24))
        assertEquals(null, key("fe80::1"))
        assertEquals(null, key("::1"))
    }

    @Test
    fun `validated cellular beats unvalidated wifi but validated wifi wins`() {
        val cell = networkSelectionPriority(4, true, true, false)
        assertTrue(cell < networkSelectionPriority(0, false, true, false))
        assertTrue(networkSelectionPriority(0, true, true, false) < cell)
    }

    @Test
    fun `losing wifi and dnsless wifi yield to a usable alternative`() {
        val cell = networkSelectionPriority(4, true, true, false)
        assertTrue(cell < networkSelectionPriority(0, true, true, true))
        assertTrue(cell < networkSelectionPriority(0, true, false, false))
        assertTrue(networkSelectionPriority(0, false, true, false) < networkSelectionPriority(4, false, true, false))
    }

    @Test
    fun `incomplete preferred network does not block a ready fallback`() {
        val readyCell = networkSelectionPriority(4, false, true, false)
        val waitingWifi = networkSelectionPriority(0, true, false, false, linkReady = false)
        assertTrue(readyCell < waitingWifi)
        assertTrue(networkSelectionPriority(0, true, true, false) < readyCell)
        assertTrue(networkSelectionPriority(4, true, true, true) < waitingWifi)
    }

    @Test
    fun `initial connect and repeated callbacks do not reset`() {
        val tracker = NetworkHandoverTracker<String>()
        assertEquals(NetworkChange.NONE, tracker.update(null))
        assertEquals(NetworkChange.NONE, tracker.update("wifi"))
        assertEquals(NetworkChange.NONE, tracker.update("wifi"))
        assertEquals(NetworkChange.RESET, tracker.update("cell"))
        assertEquals(NetworkChange.NONE, tracker.update("cell"))
    }

    @Test
    fun `outage resets once when the same network returns`() {
        val tracker = NetworkHandoverTracker<String>()
        assertEquals(NetworkChange.NONE, tracker.update("wifi"))
        tracker.markLost("wifi")
        assertEquals(NetworkChange.NONE, tracker.update(null))
        assertEquals(NetworkChange.RESET, tracker.update("wifi"))
        assertEquals(NetworkChange.NONE, tracker.update("wifi"))
    }

    @Test
    fun `handover waits for DNS then resets exactly once`() {
        val tracker = NetworkHandoverTracker<String>()
        assertEquals(NetworkChange.NONE, tracker.update("wifi"))
        assertEquals(NetworkChange.NONE, tracker.update("cell", dnsReady = false))
        assertTrue(tracker.current == "wifi")
        tracker.markLost("wifi")
        assertEquals(NetworkChange.NONE, tracker.update("cell", dnsReady = false))
        assertTrue(tracker.current == null)
        assertEquals(NetworkChange.RESET, tracker.update("cell"))
        assertEquals(NetworkChange.NONE, tracker.update("cell"))
    }

    @Test
    fun `same network path changes reset once`() {
        val tracker = NetworkHandoverTracker<String>()
        val initial = NetworkPath("wlan0", listOf("192.0.2.1/24"), listOf("default"),
            listOf("192.0.2.53:53"), false, null)
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = initial))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = initial.copy()))
        val changed = initial.copy(addresses = listOf("192.0.2.2/24"))
        assertEquals(NetworkChange.RESET, tracker.update("wifi", path = changed))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = changed))
        val privateDns = changed.copy(privateDnsActive = true, privateDnsName = "dns.example")
        assertEquals(NetworkChange.REFRESH, tracker.update("wifi", path = privateDns))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = privateDns))
        val routed = privateDns.copy(routes = listOf("new default"))
        assertEquals(NetworkChange.RESET, tracker.update("wifi", path = routed))
        val dnsChanged = routed.copy(dns = listOf("192.0.2.54:53"))
        assertEquals(NetworkChange.REFRESH, tracker.update("wifi", path = dnsChanged))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = dnsChanged))
        val mtuChanged = dnsChanged.copy(mtu = 1400)
        assertEquals(NetworkChange.RESET, tracker.update("wifi", path = mtuChanged))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = mtuChanged))
    }

    @Test
    fun `dns only changes preserve established data path`() {
        val tracker = NetworkHandoverTracker<String>()
        val initial = NetworkPath("wlan0", listOf("192.0.2.1/24"), listOf("default"),
            listOf("192.0.2.53:53"), false, null, 1500)
        tracker.update("wifi", path = initial)
        val changed = initial.copy(dns = listOf("192.0.2.54:53"))
        assertEquals(NetworkChange.REFRESH, tracker.update("wifi", path = changed))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = changed))
        val privateDns = changed.copy(privateDnsActive = true, privateDnsName = "dns.example")
        assertEquals(NetworkChange.REFRESH, tracker.update("wifi", path = privateDns))
        assertEquals(NetworkChange.RESET, tracker.update("cell", path = privateDns))
    }

    @Test
    fun `adding an address does not restart an in-progress download`() {
        val tracker = NetworkHandoverTracker<String>()
        val initial = NetworkPath("wlan0", listOf("192.0.2.1/24"), listOf("default"),
            listOf("192.0.2.53:53"), false, null, 1500)
        val expanded = initial.copy(addresses = initial.addresses + "2001:db8::1/64")
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = initial))
        assertEquals(NetworkChange.REFRESH, tracker.update("wifi", path = expanded))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = expanded))
        assertEquals(NetworkChange.RESET, tracker.update("wifi", path = initial))
    }

    @Test
    fun `the first usable source address still triggers recovery`() {
        val tracker = NetworkHandoverTracker<String>()
        val unaddressed = NetworkPath("wlan0", emptyList(), listOf("default"),
            listOf("192.0.2.53:53"), false, null, 1500)
        val addressed = unaddressed.copy(addresses = listOf("192.0.2.1/24"))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = unaddressed))
        assertEquals(NetworkChange.RESET, tracker.update("wifi", path = addressed))
    }

    @Test
    fun `suspended path resumes on the same network`() {
        val tracker = NetworkHandoverTracker<String>()
        val path = NetworkPath("wlan0", emptyList(), emptyList(), emptyList(), false, null)
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = path))
        assertEquals(NetworkChange.NONE, tracker.update(null))
        assertEquals(NetworkChange.RESET, tracker.update("wifi", path = path))
        assertEquals(NetworkChange.NONE, tracker.update("wifi", path = path))
    }

    @Test
    fun `lost current path stays invalid while replacement is incomplete`() {
        val tracker = NetworkHandoverTracker<String>()
        assertEquals(NetworkChange.NONE, tracker.update("wifi"))
        tracker.markLost("wifi")
        assertEquals(NetworkChange.NONE, tracker.update("cell", dnsReady = false))
        assertTrue(tracker.current == null)
        assertEquals(NetworkChange.RESET, tracker.update("cell"))
        assertEquals(NetworkChange.NONE, tracker.update("cell"))
    }

    @Test
    fun `late loss of old network does not reset the new one`() {
        val tracker = NetworkHandoverTracker<String>()
        assertEquals(NetworkChange.NONE, tracker.update("wifi"))
        assertEquals(NetworkChange.RESET, tracker.update("cell"))
        tracker.markLost("wifi")
        assertEquals(NetworkChange.NONE, tracker.update("cell"))
    }
}
