package com.follow.clash.service

import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.VpnService
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.LinkProperties
import android.os.Handler
import android.os.Looper
import android.os.Build
import com.follow.clash.common.AccessControlMode
import com.follow.clash.core.concord.Core
import com.follow.clash.core.concord.TunOptions
import com.follow.clash.service.models.VpnOptions
import com.follow.clash.service.models.toCIDR
import com.follow.clash.service.models.tunMtu
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.io.File

/** Runs only in the private native VPN process, after the config lease was claimed. */
internal class ConcordVpnSession(private val service: VpnService) : AutoCloseable {
    private var candidate: File? = null
    private var profileId: Long? = null
    private var tailscale = false
    private var watch: AutoCloseable? = null
    private var traffic: AutoCloseable? = null
    private val generation = android.os.SystemClock.elapsedRealtimeNanos()
    @Volatile private var up = 0L
    @Volatile private var down = 0L
    private var unregister: (() -> Unit)? = null
    private var attached = false
    private var listening = false

    fun prepare(config: String) {
        val profile = JsonParser.parseString(config).asJsonObject
        val id = profile.remove("flclash-profile")?.asLong
        val root = File(service.noBackupFilesDir, "concord")
        val home = if (id == null) root else File(root, id.toString())
        check(home.mkdirs() || home.isDirectory)
        val file = File(home, "candidate.json")
        candidate = file
        profileId = id
        tailscale = profile.has("mesh")
        val selection = profile.remove("flclash-selection") ?: JsonObject()
        require(selection.isJsonObject)
        profile.addProperty("mixed-port", 0)
        profile.addProperty("allow-lan", false)
        profile.remove("external-controller")
        profile.remove("listeners")
        file.writeText(profile.toString())
        Core.prepareVpn(home.absolutePath, file.absolutePath, Build.VERSION.SDK_INT, selection) { pem ->
            val certificate = java.security.cert.CertificateFactory.getInstance("X.509")
                .generateCertificate(pem.byteInputStream())
            val store = java.security.KeyStore.getInstance("AndroidCAStore").apply { load(null) }
            store.getCertificateAlias(certificate) != null
        }
    }

    fun start(options: VpnOptions, onFailure: () -> Unit) {
        check(options.enable && !attached)
        val addresses = buildList {
            add("198.18.0.1/30")
            if (options.ipv6) add("fdfe:dcba:9876::1/126")
        }
        val dns = buildList {
            add("198.18.0.2")
            if (options.ipv6) add("fdfe:dcba:9876::2")
        }
        val connectivity = requireNotNull(service.getSystemService(ConnectivityManager::class.java))
        val builder = service.Builder().setSession("FlClash · Concord")
            .setMtu(options.tunMtu).setBlocking(false).setMetered(false)
        if (options.allowBypass) builder.allowBypass()
        for (text in addresses) {
            val cidr = text.toCIDR()
            builder.addAddress(cidr.address, cidr.prefixLength)
        }
        for (address in dns) builder.addDnsServer(address)
        if (options.routeAddress.isEmpty()) {
            builder.addRoute("0.0.0.0", 0)
            if (options.ipv6) builder.addRoute("::", 0)
        } else {
            for (route in options.routeAddress.map(String::toCIDR)) {
                if (options.ipv6 || route.address is java.net.Inet4Address) {
                    builder.addRoute(route.address, route.prefixLength)
                }
            }
        }
        val access = options.accessControlProps
        if (access.enable) {
            when (access.mode) {
                AccessControlMode.ACCEPT_SELECTED ->
                    applyVpnAccessPackages<PackageManager.NameNotFoundException>(
                        access.acceptList + service.packageName,
                        requiredPackage = service.packageName,
                    ) { builder.addAllowedApplication(it) }
                AccessControlMode.REJECT_SELECTED ->
                    applyVpnAccessPackages<PackageManager.NameNotFoundException>(
                        access.rejectList - service.packageName,
                    ) { builder.addDisallowedApplication(it) }
            }
        }
        watchPhysicalNetwork(connectivity)
        Core.startListener().getOrThrow()
        listening = true
        watch = Core.watchTunFault(onFailure) { onFailure() }
        val tun = TunOptions(options.tunMtu, addresses, if (options.dnsHijacking) listOf("0.0.0.0") else dns,
            options.congestionController)
        val descriptor = builder.establish() ?: error("Android rejected the Concord VPN")
        descriptor.use {
            Core.startTun(
                it.detachFd(),
                service::protect,
                { protocol, source, target -> connectivity.getConnectionOwnerUid(protocol, source, target) },
                { uid -> service.packageManager.getPackagesForUid(uid)?.firstOrNull().orEmpty() },
                tun,
            )
        }
        attached = true
        traffic = Core.watchTraffic(false, onFailure) { upload, download ->
            up = upload
            down = download
        }
    }

    fun snapshot(withGroups: Boolean): String = JsonObject().apply {
        addProperty("generation", generation)
        addProperty("profileId", profileId)
        addProperty("tailscale", tailscale)
        addProperty("upload", up)
        addProperty("download", down)
        addProperty("trafficAvailable", true)
        if (withGroups) add("groups", Core.vpnGroups())
    }.toString()

    fun command(method: String, argument: String): String {
        check(attached && (tailscale || !method.startsWith("mesh.")))
        return Core.sessionCommand(method, argument)
    }

    fun select(group: String, proxy: String, expectedGeneration: Long) {
        check(expectedGeneration == generation) { "Concord session has changed" }
        Core.selectVpnProxy(group, proxy)
    }

    private fun watchPhysicalNetwork(manager: ConnectivityManager) {
        val handler = Handler(Looper.getMainLooper())
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        val closed = java.util.concurrent.atomic.AtomicBoolean()
        val callback = object : ConnectivityManager.NetworkCallback() {
            var current: Network? = null
            var published: Network? = null
            var servers: List<String>? = null

            override fun onAvailable(network: Network) {
                if (!closed.get()) current = network
            }

            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                if (closed.get() || network != current) return
                val dns = properties.dnsServers.mapNotNull { address ->
                    val host = address.hostAddress ?: return@mapNotNull null
                    if (address is java.net.Inet6Address) "[$host]:53" else "$host:53"
                }.distinct()
                if (published == network && dns == servers) return
                val changed = published != null && published != network
                if (Core.updateNetwork(dns, changed)) {
                    published = network
                    servers = dns
                }
            }

            override fun onLost(network: Network) {
                if (closed.get() || current != network) return
                current = null
                servers = null
                Core.updateNetwork(emptyList(), false)
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            manager.registerBestMatchingNetworkCallback(request, callback, handler)
        } else {
            manager.requestNetwork(request, callback, handler)
        }
        unregister = {
            closed.set(true)
            manager.unregisterNetworkCallback(callback)
        }
    }

    fun resetNetwork() {
        Core.updateNetwork(null, true)
    }

    override fun close() {
        try {
            unregister?.invoke()
            traffic?.close()
            watch?.close()
            if (attached) Core.stopTun()
        } finally {
            if (listening) Core.stopListener()
            candidate?.delete()
        }
    }
}
