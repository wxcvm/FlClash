package com.follow.clash

import com.follow.clash.models.SharedState
import io.flutter.embedding.engine.FlutterEngine
import kotlinx.coroutines.Deferred
import java.io.File

object ServiceState {
    private val machine = ServiceStateMachine(AndroidServiceStateHost)

    private val pendingQuickStart = java.util.concurrent.atomic.AtomicBoolean()

    internal fun queueQuickStart() = pendingQuickStart.compareAndSet(false, true)
    internal fun takeQuickStart() = pendingQuickStart.getAndSet(false)

    val runState = machine.runState

    val isRunRequested: Boolean
        get() = machine.isRunRequested

    fun attachFlutterEngine(engine: FlutterEngine) =
        AndroidServiceStateHost.attachFlutterEngine(engine)

    fun detachFlutterEngine(engine: FlutterEngine) =
        AndroidServiceStateHost.detachFlutterEngine(engine)

    suspend fun handleToggleAction() = machine.handleToggleAction()

    suspend fun handleStartAction() = machine.handleStartAction()

    suspend fun handleSystemVpnStart() = machine.handleSystemVpnStart()

    suspend fun handleStopAction() = machine.handleStopAction()

    suspend fun handleVpnRevokeAction() = machine.handleVpnRevokeAction()

    suspend fun awaitRunTime(): Long = machine.awaitRunTime()

    fun requestStart(): Deferred<Boolean> = machine.requestStart()

    internal fun requestNativeStart(config: File, allowFallback: Boolean = false): Deferred<NativeStartResult> =
        machine.requestNativeStart(config, allowFallback)

    internal fun requestMihomoStart(): Deferred<Boolean> = machine.requestMihomoStart()

    fun requestStop(): Deferred<Boolean> {
        takeQuickStart()
        return machine.requestStop()
    }

    fun syncSharedState(state: SharedState) {
        ServiceController.rememberSharedState(state)
        machine.syncSharedState(state)
    }

    internal fun captureRequestToken(): RunRequest = machine.captureRequestToken()

    internal suspend fun handleServiceLost(token: RunRequest, crashedNative: com.follow.clash.service.models.VpnOptions? = null) =
        machine.handleServiceLost(token, crashedNative)
}
