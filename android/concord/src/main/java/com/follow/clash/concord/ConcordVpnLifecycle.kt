package com.follow.clash.concord

import com.google.gson.JsonObject
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/** Android retains the descriptor until detaching it. A failed detach must keep it locally owned. */
interface ConcordTunnelLease : AutoCloseable {
    fun detachFd(): Int
}

/** The adapter must consume a detached descriptor even if adoption returns zero. */
interface ConcordVpnBackend {
    fun prepare(home: File, profile: File, sdkInt: Int): ConcordProfileReady
    fun installPlatformHost(host: PlatformHost?)
    fun startEngine()
    fun isHealthyRunning(): Boolean
    fun adoptFd(fd: Int): Long
    fun startInheritedTun(handle: Long, plan: ConcordTunPlan)
    fun stopTun()
    fun stopEngine()
    /** Close transport and recycle the dedicated candidate process. Never a shared process. */
    fun dispose()
}

class ConcordTunPlan(
    val mtu: Int,
    addresses: List<String>,
    dnsServers: List<String>,
    val congestionController: String? = null,
) {
    val addresses = addresses.toList()
    val dnsServers = dnsServers.toList()

    init {
        require(mtu in 576..65535 && this.addresses.isNotEmpty())
        require(this.addresses.none(String::isBlank) && this.dnsServers.none(String::isBlank))
    }
}

class ConcordVpnRejected(val stage: String) : Exception("Concord VPN rejected: $stage")

/**
 * One candidate for a private Concord VPN process. Calls are serialized on the service worker,
 * never the Android main thread. The incumbent and system routes outside this lease are not
 * changed by the candidate. The Android service still owns permission and publishing readiness.
 */
class ConcordVpnLifecycle(private val backend: ConcordVpnBackend) : AutoCloseable {
    private enum class State { NEW, PREPARED, RUNNING, CLOSED }
    private var state = State.NEW
    private var operating = false
    private var hostAttempted = false
    private var engineAttempted = false
    private var adoptionAttempted = false
    private var localLease: ConcordTunnelLease? = null

    @Synchronized
    fun prepare(home: File, profile: File, sdkInt: Int): ConcordProfileReady {
        checkState(State.NEW)
        operating = true
        try {
            return backend.prepare(home, profile, sdkInt).also { state = State.PREPARED }
        } catch (_: Throwable) {
            fail("profile")
        } finally {
            operating = false
        }
    }

    /** Establish obtains the Android descriptor only after the core reports healthy running. */
    @Synchronized
    fun start(host: PlatformHost, plan: ConcordTunPlan, establish: () -> ConcordTunnelLease) {
        checkState(State.PREPARED)
        operating = true
        var phase = "platform"
        try {
            hostAttempted = true
            backend.installPlatformHost(host)
            phase = "engine"
            engineAttempted = true
            backend.startEngine()
            require(backend.isHealthyRunning())
            phase = "establish"
            val lease = establish()
            localLease = lease
            phase = "pre-transfer"
            require(backend.isHealthyRunning())
            phase = "descriptor"
            val fd = lease.detachFd()
            require(fd >= 0)
            // Only the core may close this descriptor from the adopt boundary onward.
            localLease = null
            adoptionAttempted = true
            val handle = backend.adoptFd(fd)
            require(handle != 0L)
            phase = "tun"
            backend.startInheritedTun(handle, plan)
            require(backend.isHealthyRunning())
            state = State.RUNNING
        } catch (_: Throwable) {
            fail(phase)
        } finally {
            operating = false
        }
    }

    @Synchronized
    fun isRunning(): Boolean = state == State.RUNNING

    @Synchronized
    override fun close() {
        if (operating) throw ConcordVpnRejected("state")
        if (state != State.CLOSED && !cleanup()) throw ConcordVpnRejected("cleanup")
    }

    private fun checkState(wanted: State) {
        if (operating || state != wanted) throw ConcordVpnRejected("state")
    }

    private fun fail(phase: String): Nothing {
        throw ConcordVpnRejected(if (cleanup()) phase else "cleanup")
    }

    private fun cleanup(): Boolean {
        // Final before invoking callbacks; a repeated or reentrant close cannot transfer a FD twice.
        state = State.CLOSED
        var successful = true
        fun attempt(action: () -> Unit) {
            try { action() } catch (_: Throwable) { successful = false }
        }
        localLease?.let { lease -> attempt(lease::close) }
        localLease = null
        // tun.stop clears adoption handles that never reached successful tun.start, too.
        if (adoptionAttempted) attempt(backend::stopTun)
        if (engineAttempted) attempt(backend::stopEngine)
        if (hostAttempted) attempt { backend.installPlatformHost(null) }
        attempt(backend::dispose)
        return successful
    }
}

/** Android-side AAR adapter, deliberately not exposed to Flutter or the existing services. */
class NativeConcordVpnBackend(
    private val disposePrivateProcess: () -> Unit,
    private val client: CoreClient = CoreClient(NativeCore),
) : ConcordVpnBackend {
    override fun prepare(home: File, profile: File, sdkInt: Int): ConcordProfileReady {
        check(processClaimed.compareAndSet(false, true)) { "Concord process already claimed" }
        ownsProcess = true
        NativeCore.load()
        return ConcordProfileGate(client).prepare(home, profile, sdkInt)
    }

    private var ownsProcess = false

    override fun installPlatformHost(host: PlatformHost?) {
        NativeCore.setPlatformHost(host)
    }

    override fun startEngine() = command("engine.start")

    override fun isHealthyRunning(): Boolean {
        val snapshot = client.snapshot("engine.state", emptyMap()) ?: return false
        val engine = snapshot.getAsJsonObject("snapshot") ?: return false
        return engine.get("state")?.asString == "running" &&
            !engine.has("kind") &&
            (!engine.has("faults") || engine.getAsJsonArray("faults").isEmpty)
    }

    override fun adoptFd(fd: Int): Long = NativeCore.adoptFd(fd)

    override fun startInheritedTun(handle: Long, plan: ConcordTunPlan) = command(
        "tun.start",
        buildMap {
            put("source", mapOf("kind" to "inherited", "handle" to handle.toULong().toString().toBigInteger()))
            put("mtu", plan.mtu)
            put("address", plan.addresses)
            put("dns", plan.dnsServers)
            plan.congestionController?.let { put("congestionController", it) }
        },
    )

    override fun stopTun() = command("tun.stop")

    override fun stopEngine() = command("engine.stop")

    override fun dispose() {
        if (!ownsProcess) return
        try {
            client.close()
        } finally {
            disposePrivateProcess()
        }
    }

    private fun command(method: String, params: Map<String, Any> = emptyMap()) {
        check(client.call(method, params) is JsonObject)
    }

    private companion object {
        // A private runtime is never reused after stop/error; it must be restarted by the service.
        val processClaimed = AtomicBoolean()
    }
}
