package com.follow.clash.service

import android.app.Activity
import android.app.Instrumentation
import android.content.*
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.*
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

class ProofService : VpnService() {
    inner class Local : Binder() { fun newBuilder() = Builder() }
    override fun onBind(intent: Intent): IBinder? =
        if (intent.action == "test.fic.builderproof.CHECK") Local() else super.onBind(intent)
}

class BuilderProof : Instrumentation() {
    private var phase = ""
    override fun onCreate(args: Bundle) {
        super.onCreate(args)
        phase = args.getString("phase").orEmpty()
        start()
    }
    override fun onStart() {
        val answer = Bundle()
        try {
            verify(answer)
            answer.putString("proof", "FIC_BUILDER_DIAGNOSTICS_COMPLETE:$phase")
            finish(Activity.RESULT_OK, answer)
        } catch (e: Exception) {
            answer.putString("proof", "FIC_BUILDER_ERROR:${e.javaClass.simpleName}:${e.message}")
            finish(Activity.RESULT_CANCELED, answer)
        }
    }
    private fun verify(answer: Bundle) {
        require(phase in setOf("installed", "stale"))
        val ctx = targetContext
        val future = ArrayBlockingQueue<ProofService.Local>(1)
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                future.add(binder as ProofService.Local)
            }
            override fun onServiceDisconnected(name: ComponentName) {}
        }
        val intent = Intent(ctx, ProofService::class.java).setAction("test.fic.builderproof.CHECK")
        check(ctx.bindService(intent, connection, Context.BIND_AUTO_CREATE))
        try {
            val real = checkNotNull(future.poll(8, TimeUnit.SECONDS))
            val dummy = "test.fic.builderdummy"
            val self = ctx.packageName
            val never = "test.fic.builderproof.neverinstalled"
            fun isInstalled(name: String): Boolean = try {
                @Suppress("DEPRECATION")
                ctx.packageManager.getApplicationInfo(name, 0)
                true
            } catch (_: PackageManager.NameNotFoundException) {
                false
            }
            check(isInstalled(dummy) == (phase == "installed")) {
                "Public PackageManager did not confirm expected dummy state: $phase"
            }
            check(!isInstalled(never)) { "Never-installed control already present" }
            answer.putString("installed_control", "dummy=" + isInstalled(dummy) + ";never=false")

            for (allow in listOf(true, false)) {
                val mode = if (allow) "allow" else "deny"
                val next = if (allow) self else "android"
                check(isInstalled(next)) { "Expected successor missing: $next" }

                fun register(native: VpnService.Builder, name: String) {
                    if (allow) native.addAllowedApplication(name) else native.addDisallowedApplication(name)
                }

                for ((control, name) in listOf("dummy" to dummy, "never" to never)) {
                    val raw = real.newBuilder()
                    val rawAccepts = try {
                        register(raw, name)
                        true
                    } catch (_: PackageManager.NameNotFoundException) {
                        false
                    }
                    answer.putString("${mode}_${control}_raw", if (rawAccepts) "accepted" else "typed_rejected")
                    if (phase == "installed" && control == "dummy") {
                        check(rawAccepts) { "Installed control rejected: $mode" }
                    }
                    if (phase == "stale" && control == "dummy") {
                        answer.putString("${mode}_original_strict_gate", if (rawAccepts) "mismatch_raw_accepted" else "matched_raw_typed_rejection")
                    }
                    val tested = real.newBuilder()
                    val attempted = mutableListOf<String>()
                    val added = mutableListOf<String>()
                    applyVpnAccessPackages<PackageManager.NameNotFoundException>(
                        listOf(name, next, next), requiredPackage = if (allow) self else null,
                    ) { candidate ->
                        attempted.add(candidate)
                        register(tested, candidate)
                        added.add(candidate)
                    }
                    check(attempted == listOf(name, next))
                    check(added == if (rawAccepts) listOf(name, next) else listOf(next)) {
                        "Helper diverged from real Builder: $mode/$control"
                    }
                    answer.putString("${mode}_${control}_helper", if (rawAccepts) "retained" else "skipped_typed_rejection")
                }
            }
        } finally {
            ctx.unbindService(connection)
        }
    }
}
