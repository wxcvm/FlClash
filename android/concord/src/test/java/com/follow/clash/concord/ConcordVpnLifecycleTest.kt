package com.follow.clash.concord

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class ConcordVpnLifecycleTest {
    private val home = File(".")
    private val profile = File("./config.yaml")
    private val plan = ConcordTunPlan(1400, listOf("10.0.0.1/30"), listOf("10.0.0.2"))
    private val host = object : PlatformHost {
        override fun protect(fd: Int) = true
        override fun resolveUid(protocol: Int, source: String, target: String) = 1000
        override fun resolvePackage(uid: Int) = "fixture-only"
    }

    private class Backend : ConcordVpnBackend {
        val events = mutableListOf<String>()
        var throwOn = emptySet<String>()
        var health = ArrayDeque(listOf(true, true, true))
        var handle = 7L
        var lastTunPlan: ConcordTunPlan? = null
        private fun note(event: String) {
            events.add(event)
            if (event in throwOn) error("fixture-private")
        }
        override fun prepare(home: File, profile: File, sdkInt: Int): ConcordProfileReady {
            note("prepare")
            return ConcordProfileReady(1.toBigInteger(), "rule", 0)
        }
        override fun installPlatformHost(host: PlatformHost?) = note(if (host != null) "host" else "unhost")
        override fun startEngine() = note("engine")
        override fun isHealthyRunning(): Boolean {
            note("healthy")
            return health.removeFirst()
        }
        override fun adoptFd(fd: Int): Long {
            note("adopt $fd")
            return handle
        }
        override fun startInheritedTun(handle: Long, plan: ConcordTunPlan) {
            note("tun $handle")
            lastTunPlan = plan
        }
        override fun stopTun() = note("stop tun")
        override fun stopEngine() = note("stop engine")
        override fun dispose() = note("dispose")
        fun lease(failDetach: Boolean = false) = object : ConcordTunnelLease {
            override fun detachFd(): Int {
                note("detach")
                check(!failDetach)
                return 42
            }
            override fun close() = note("close lease")
        }
    }

    private fun prepared(backend: Backend) =
        ConcordVpnLifecycle(backend).also { it.prepare(home, profile, 35) }

    @Test
    fun readinessRequiresTunAndNoSecondUse() {
        val backend = Backend()
        val vpn = prepared(backend)
        assertFalse(vpn.isRunning())
        vpn.start(host, plan) {
            assertEquals("healthy", backend.events.last())
            assertFalse(vpn.isRunning())
            assertEquals("state", assertThrows(ConcordVpnRejected::class.java, vpn::close).stage)
            backend.lease()
        }
        assertTrue(vpn.isRunning())
        assertEquals(plan, backend.lastTunPlan)
        assertEquals(listOf("prepare", "host", "engine", "healthy", "healthy", "detach", "adopt 42", "tun 7", "healthy"), backend.events)
        assertEquals("state", assertThrows(ConcordVpnRejected::class.java) {
            vpn.start(host, plan) { error("used twice") }
        }.stage)
        vpn.close()
        vpn.close()
        assertFalse(vpn.isRunning())
        assertEquals(listOf("stop tun", "stop engine", "unhost", "dispose"), backend.events.takeLast(4))
        assertFalse("close lease" in backend.events)
    }

    @Test
    fun rejectedProfileHasNoEffectsExceptDisposal() {
        val backend = Backend().apply { throwOn = setOf("prepare") }
        val vpn = ConcordVpnLifecycle(backend)
        val ex = assertThrows(ConcordVpnRejected::class.java) { vpn.prepare(home, profile, 35) }
        assertEquals("profile", ex.stage)
        assertNull(ex.cause)
        assertEquals(listOf("prepare", "dispose"), backend.events)
    }

    @Test
    fun unhealthyEngineDoesNotEstablishAndroidVpn() {
        val backend = Backend().apply { health = ArrayDeque(listOf(false)) }
        val vpn = prepared(backend)
        var established = false
        val ex = assertThrows(ConcordVpnRejected::class.java) {
            vpn.start(host, plan) { established = true; backend.lease() }
        }
        assertEquals("engine", ex.stage)
        assertFalse(established)
        assertEquals(listOf("stop engine", "unhost", "dispose"), backend.events.takeLast(3))
    }

    @Test
    fun readinessLostWhileEstablishingClosesTheLeaseBeforeDetach() {
        val backend = Backend().apply { health = ArrayDeque(listOf(true, false)) }
        val vpn = prepared(backend)
        val ex = assertThrows(ConcordVpnRejected::class.java) { vpn.start(host, plan) { backend.lease() } }
        assertEquals("pre-transfer", ex.stage)
        assertEquals(listOf("close lease", "stop engine", "unhost", "dispose"), backend.events.takeLast(4))
        assertFalse("detach" in backend.events)
        assertFalse("adopt 42" in backend.events)
    }

    @Test
    fun failedDetachClosesOnlyLocalLease() {
        val backend = Backend()
        val vpn = prepared(backend)
        val ex = assertThrows(ConcordVpnRejected::class.java) { vpn.start(host, plan) { backend.lease(true) } }
        assertEquals("descriptor", ex.stage)
        assertEquals(listOf("close lease", "stop engine", "unhost", "dispose"), backend.events.takeLast(4))
    }

    @Test
    fun zeroOrThrownAdoptionNeverClosesTransferredDescriptorLocally() {
        for (throws in listOf(false, true)) {
            val backend = Backend().apply {
                handle = 0
                if (throws) throwOn = setOf("adopt 42")
            }
            val vpn = prepared(backend)
            val ex = assertThrows(ConcordVpnRejected::class.java) { vpn.start(host, plan) { backend.lease() } }
            assertEquals("descriptor", ex.stage)
            assertEquals(listOf("stop tun", "stop engine", "unhost", "dispose"), backend.events.takeLast(4))
            assertFalse("close lease" in backend.events)
            assertFalse("tun 0" in backend.events)
        }
    }

    @Test
    fun failedTunRpcOrUnhealthyPostCheckCannotBecomeRunning() {
        for (rpcFails in listOf(false, true)) {
            val backend = Backend().apply {
                if (rpcFails) throwOn = setOf("tun 7") else health = ArrayDeque(listOf(true, true, false))
            }
            val vpn = prepared(backend)
            val ex = assertThrows(ConcordVpnRejected::class.java) { vpn.start(host, plan) { backend.lease() } }
            assertEquals("tun", ex.stage)
            assertFalse(vpn.isRunning())
            assertEquals(listOf("stop tun", "stop engine", "unhost", "dispose"), backend.events.takeLast(4))
        }
    }

    @Test
    fun cleanupFailureStillAttemptsEveryOperationAndRedactsItsCause() {
        val backend = Backend().apply { throwOn = setOf("tun 7", "stop tun", "stop engine", "unhost", "dispose") }
        val vpn = prepared(backend)
        val ex = assertThrows(ConcordVpnRejected::class.java) { vpn.start(host, plan) { backend.lease() } }
        assertEquals("cleanup", ex.stage)
        assertNull(ex.cause)
        assertEquals(listOf("stop tun", "stop engine", "unhost", "dispose"), backend.events.takeLast(4))
    }
}
