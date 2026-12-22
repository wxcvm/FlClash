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
            verify()
            answer.putString("proof", "FIC_BUILDER_OK:$phase")
            finish(Activity.RESULT_OK, answer)
        } catch (e: Exception) {
            answer.putString("proof", "FIC_BUILDER_ERROR:${e.javaClass.simpleName}:${e.message}")
            finish(Activity.RESULT_CANCELED, answer)
        }
    }
    private fun verify() {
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
            for (allow in listOf(true, false)) {
                val native = real.newBuilder()
                fun register(name: String) {
                    if (allow) native.addAllowedApplication(name) else native.addDisallowedApplication(name)
                }
                if (phase == "installed") {
                    register(dummy)
                    continue
                }
                try {
                    register(dummy)
                    error("Uninstalled app was accepted by raw Builder")
                } catch (_: PackageManager.NameNotFoundException) { }
                val attempted = mutableListOf<String>()
                val added = mutableListOf<String>()
                // Real FIC deny-list excludes self, so use a guaranteed installed Android package there.
                val next = if (allow) self else "android"
                applyVpnAccessPackages<PackageManager.NameNotFoundException>(
                    listOf(dummy, next, next), requiredPackage = if (allow) self else null,
                ) { name ->
                    attempted.add(name)
                    register(name)
                    added.add(name)
                }
                check(attempted == listOf(dummy, next) && added == listOf(next))
            }
        } finally {
            ctx.unbindService(connection)
        }
    }
}
