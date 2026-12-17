package com.follow.clash

import android.app.ActivityManager
import android.app.Instrumentation
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Process
import com.follow.clash.common.AccessControlMode
import com.follow.clash.models.SharedState
import com.follow.clash.service.ConcordVpnControl
import com.follow.clash.service.MihomoCoreControl
import com.follow.clash.service.models.AccessControlProps
import com.follow.clash.service.models.VpnOptions
import com.google.gson.JsonParser
import java.io.File
import kotlin.io.path.createTempDirectory
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject

/** Dedicated, consented test device only. Concord takes the full IPv4 route. */
internal class ConcordVpnAcceptance(private val runner: Instrumentation, private val askConsent: Boolean) : VpnAcceptanceProbes() {
    private val context = runner.targetContext
    private val cm = requireNotNull(context.getSystemService(ConnectivityManager::class.java))
    private val am = requireNotNull(context.getSystemService(ActivityManager::class.java))
    private val reports = JSONArray()
    private val options = VpnOptions(
        enable = true, port = 0, ipv6 = false, dnsHijacking = false,
        accessControlProps = AccessControlProps(false, AccessControlMode.ACCEPT_SELECTED, emptyList(), emptyList()),
        allowBypass = false, systemProxy = false, bypassDomain = emptyList(),
        stack = "gvisor", routeAddress = emptyList(), mtu = 1500,
    )
    private val appOnly = options.copy(
        accessControlProps = options.accessControlProps.copy(enable = true, acceptList = listOf(context.packageName)),
    )

    private val fixture = """
        mixed-port: 0
        allow-lan: false
        ipv6: false
        mode: rule
        dns:
          enable: true
          ipv6: false
          nameserver: [https://1.1.1.1/dns-query]
        rules:
          - IP-CIDR,1.1.1.1/32,DIRECT,no-resolve
          - MATCH,REJECT
    """.trimIndent()

    fun run(result: Bundle) {
        result.putString("checkpoint", "preflight")
        check(context.packageName == "com.follow.clash.dev" && runner.context.packageName == "com.follow.clash.dev.test")
        check(context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0)
        check(Build.VERSION.SDK_INT >= 29 && Build.SUPPORTED_ABIS.firstOrNull() == "arm64-v8a" && Process.is64Bit())
        check(MihomoCoreControl.enabled(context) && ConcordVpnControl.isAvailable(context))
        val config = File(context.filesDir, "config.yaml")
        check(idle() && !config.exists() && pid("mihomo") == null)
        check(!context.getSharedPreferences("FlutterSharedPreferences", 0).contains("flutter.sharedState"))
        val activity = runner.startActivitySync(Intent().setClassName(context, "com.follow.clash.VpnAcceptanceActivity")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        try {
            runner.waitForIdleSync()
            val permission = VpnService.prepare(context)
            if (permission != null) {
                result.putString("checkpoint", "consent")
                check(askConsent)
                // Android's VPN dialog identifies the requesting app via getCallingPackage().
                runner.runOnMainSync {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(permission, 9031)
                }
                runBlocking {
                    withTimeout(60_000) {
                        while (VpnService.prepare(context) != null) delay(500)
                    }
                }
                runner.waitForIdleSync()
            }
            check(idle() && VpnService.prepare(context) == null)
            val home = createTempDirectory(context.cacheDir.toPath(), "concord-acceptance-").toFile()
            var ownsConfig = false
            try {
                ownsConfig = config.createNewFile()
                check(ownsConfig)
                config.writeText(fixture)
                runBlocking { withTimeout(180_000) { exercise(home, config, result) } }
            } finally {
                val checkpoint = result.getString("checkpoint")
                result.putString("checkpoint", "cleanup")
                try {
                    if (ownsConfig) runBlocking {
                        withTimeout(25_000) {
                            check(ServiceState.requestStop().await())
                            waitUntil { idle() }
                        }
                    }
                } finally {
                    try {
                        if (ownsConfig && config.exists()) {
                            check(config.length() == fixture.length.toLong() && config.readText() == fixture)
                            check(config.delete())
                        }
                    } finally {
                        check(home.deleteRecursively())
                    }
                }
                result.putString("checkpoint", checkpoint)
            }
        } finally {
            runner.runOnMainSync { activity.finish() }
        }
        reports.put(JSONObject().put("phase", "stopped").put("cleanup", true))
        result.putString("acceptanceJson", reports.toString())
        result.putString("checkpoint", "complete")
    }

    private suspend fun exercise(home: File, profile: File, result: Bundle) {
        val invalid = home.resolve("invalid.yaml").apply { writeText("rules: [\n") }
        // No base: both the initial setup and the switch back read the exact private config.yaml.
        val setup = JSONObject().put("selected-map", JSONObject()).put("options", JSONObject())
        result.putString("checkpoint", "mihomo-initial")
        ServiceState.syncSharedState(SharedState(
            vpnOptions = appOnly, setupParams = JsonParser.parseString(setup.toString()).asJsonObject,
        ))
        check(ServiceController.quickSetup(
            ServiceStateMachine.initParams(context.filesDir.path, Build.VERSION.SDK_INT), setup.toString(),
        ).getOrThrow().isEmpty())
        check(ServiceState.requestStart().await())
        val first = phase("mihomo-initial", null)
        result.putString("checkpoint", "preflight-rejected")
        for ((candidate, file) in listOf(appOnly to profile, options to invalid)) {
            val rejected = ServiceController.startConcordForDiagnostic(candidate, file)
            check(!rejected.started && !rejected.restoredMihomo && rejected.error.isNotBlank())
            check(vpns().singleOrNull() == first.network && pid("mihomo") == first.pid)
            waitUntil { pid("concord") == null && stagingEmpty() }
        }
        check(phase("preflight-rejected", null) == first)

        result.putString("checkpoint", "concord-1")
        val concord = startConcord("concord-1", profile, first)
        result.putString("checkpoint", "mihomo-restored")
        check(ServiceState.requestMihomoStart().await())
        val restored = phase("mihomo-restored", null, concord)
        check(restored.pid != first.pid && stagingEmpty())
        result.putString("checkpoint", "concord-2")
        val again = startConcord("concord-2", profile, restored)
        check(again.pid != concord.pid)
        result.putString("checkpoint", "stop")
        check(ServiceState.requestStop().await())
        waitUntil { idle() }
    }

    private suspend fun startConcord(name: String, profile: File, previous: Owner): Owner {
        val started = ServiceController.startConcordForDiagnostic(options, profile)
        check(started.started && !started.restoredMihomo && started.error.isEmpty())
        return phase(name, profile, previous)
    }

    private data class Owner(val network: Network, val pid: Int)

    private suspend fun phase(name: String, profile: File?, previous: Owner? = null): Owner {
        val concord = profile != null
        val core = if (concord) "concord" else "mihomo"
        val other = if (concord) "mihomo" else "concord"
        // Both cores use 198.18.0.1; a matching source address alone could be the old tunnel.
        waitUntil {
            pid(core) != null && pid(other) == null && pid("singbox") == null &&
                vpns().singleOrNull()?.let { it != previous?.network && matchesTun(it) } == true
        }
        val owner = Owner(vpns().single(), requireNotNull(pid(core)))
        check(owner.pid != previous?.pid && owner.pid != Process.myPid())
        checkOwner(profile)
        val reply = JSONObject(rpc("""{"id":"acceptance","method":"core.initialized"}"""))
        check(reply.getString("id") == "acceptance")
        if (concord) check(reply.getJSONObject("error").getString("code") == "core_unavailable")
        else check(reply.isNull("error") && reply.getBoolean("result"))
        val tls = https(owner.network, "198.18.0.1")
        val dns = dns(owner.network, "198.18.0.1", "198.18.0.2")
        checkOwner(profile)
        check(vpns().singleOrNull() == owner.network && matchesTun(owner.network))
        check(pid(core) == owner.pid && pid(other) == null && pid("singbox") == null)
        reports.put(JSONObject().put("phase", name).put("owner", core).put("pid", owner.pid)
            .put("network", owner.network.networkHandle).put("tlsMs", tls).put("dnsMs", dns))
        return owner
    }

    private fun checkOwner(profile: File?) {
        val runtime = requireNotNull(ServiceController.runtime)
        check(runtime.vpn && runtime.nativeConfigPath == profile?.path)
        check(ServiceController.hasNativeOwner == (profile != null))
        check(ServiceController.mihomoSuspended == (profile != null))
        check(ServiceState.isRunRequested && ServiceState.runState.value == RunState.STARTED)
    }

    private fun matchesTun(network: Network): Boolean {
        val link = cm.getLinkProperties(network) ?: return false
        return link.linkAddresses.any { it.address.hostAddress == "198.18.0.1" } &&
            link.dnsServers.any { it.hostAddress == "198.18.0.2" } &&
            link.routes.any { it.isDefaultRoute && it.destination.address.hostAddress == "0.0.0.0" }
    }

    @Suppress("DEPRECATION")
    private fun vpns() = cm.allNetworks.filter {
        cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
    }

    private fun pid(core: String) = am.runningAppProcesses.orEmpty().singleOrNull {
        it.uid == Process.myUid() && it.processName == context.packageName + ":" + core
    }?.pid

    private fun stagingEmpty(): Boolean {
        val root = File(context.cacheDir, "concord-vpn")
        return !root.exists() || root.list()?.isEmpty() == true
    }

    private fun idle() = ServiceState.runState.value == RunState.STOPPED && !ServiceState.isRunRequested &&
        ServiceController.runtime == null && !ServiceController.hasNativeOwner && !ServiceController.mihomoSuspended &&
        vpns().isEmpty() && pid("concord") == null && pid("singbox") == null && stagingEmpty()

    private suspend fun waitUntil(ready: () -> Boolean) = withTimeout(15_000) {
        while (!ready()) delay(100)
    }
}
