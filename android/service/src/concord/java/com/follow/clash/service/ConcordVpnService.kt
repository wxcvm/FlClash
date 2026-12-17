package com.follow.clash.service

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.ConnectivityManager
import android.net.InetAddresses
import android.net.VpnService
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.os.Process
import android.system.Os
import android.system.OsConstants
import com.follow.clash.concord.ConcordTunPlan
import com.follow.clash.concord.ConcordTunnelLease
import com.follow.clash.concord.ConcordVpnLifecycle
import com.follow.clash.concord.NativeConcordVpnBackend
import com.follow.clash.concord.PlatformHost
import java.io.File
import java.net.InetSocketAddress
import java.net.URI
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.io.path.createTempDirectory

/** The experimental private owner is packaged only with explicit opt-in. */
class ConcordVpnService : VpnService() {
    private val lock = Any()
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var owner: IBinder? = null
    private var death: IBinder.DeathRecipient? = null
    private var candidate: ConcordVpnLifecycle? = null
    private var home: File? = null
    @Volatile private var retiring = false
    @Volatile private var running = false

    private val broker = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code !in ConcordVpnControl.VALIDATE..ConcordVpnControl.PID || reply == null) {
                return super.onTransact(code, data, reply, flags)
            }
            data.enforceInterface(ConcordVpnControl.TOKEN)
            if (Binder.getCallingUid() != Process.myUid()) throw SecurityException("Private Concord VPN control")
            val token = data.readStrongBinder() ?: throw SecurityException("Missing Concord VPN controller")
            synchronized(lock) {
                val existing = owner
                if (existing != null && existing != token) throw SecurityException("Wrong Concord VPN controller")
                check(Build.VERSION.SDK_INT >= 29 && inPrivateProcess())
                val admission = concordBrokerAdmission(code, existing != null, retiring, candidate != null, running)
                if (admission == ConcordBrokerAdmission.RETIRING_STOP) {
                    reply.writeNoException()
                    reply.writeInt(0)
                    return true
                }
                if (admission != ConcordBrokerAdmission.ACCEPT) {
                    // Reject duplicate handoffs without tearing down a live owner's session.
                    reply.writeException(IllegalStateException("Concord VPN command out of sequence"))
                    return true
                }
                try {
                    val result = when (code) {
                        ConcordVpnControl.VALIDATE -> { validateLocked(token, data); 0 }
                        ConcordVpnControl.START -> {
                            val flag = data.readInt()
                            require(flag in 0..1)
                            startLocked(flag == 1, data.readInt(), data.readString())
                            0
                        }
                        ConcordVpnControl.STOP -> { retireLocked(); 0 }
                        ConcordVpnControl.STATUS -> if (running && candidate?.isRunning() == true) 1 else 0
                        else -> Process.myPid()
                    }
                    reply.writeNoException()
                    reply.writeInt(result)
                } catch (_: Throwable) {
                    // Authenticated owners only; never include raw YAML, RPC errors or private paths.
                    if (owner == token && (code == ConcordVpnControl.VALIDATE || code == ConcordVpnControl.START)) {
                        runCatching(::retireLocked)
                    }
                    reply.writeException(IllegalStateException("Concord VPN command rejected"))
                }
            }
            return true
        }
    }

    private fun validateLocked(token: IBinder, data: Parcel) {
        check(owner == null && candidate == null)
        val notify = IBinder.DeathRecipient(::retireAsync)
        token.linkToDeath(notify, 0)
        death = notify
        owner = token
        val privateRoot = File(cacheDir, "concord-vpn")
        check(privateRoot.isDirectory || privateRoot.mkdirs())
        val directory = createTempDirectory(privateRoot.toPath(), "candidate-").toFile()
        home = directory
        val profile = directory.resolve("config.yaml")
        val incoming = ParcelFileDescriptor.CREATOR.createFromParcel(data)
        ParcelFileDescriptor.AutoCloseInputStream(incoming).use { input ->
            val stat = Os.fstat(incoming.fileDescriptor)
            require(OsConstants.S_ISREG(stat.st_mode) && stat.st_size in 1..MAX_CONFIG.toLong())
            profile.outputStream().use { output ->
                val buffer = ByteArray(16384)
                var total = 0
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    total += n
                    require(total <= MAX_CONFIG)
                    output.write(buffer, 0, n)
                }
                require(total > 0)
            }
        }
        val next = ConcordVpnLifecycle(NativeConcordVpnBackend(disposePrivateProcess = ::scheduleExit))
        candidate = next
        next.prepare(directory, profile, Build.VERSION.SDK_INT)
    }

    private fun startLocked(ipv6: Boolean, mtu: Int, congestion: String?) {
        check(!running && prepare(this) == null)
        require(mtu in 1280..65535)
        require(congestion == null || congestion.length <= 64)
        promote("Starting Concord")
        val plan = ConcordTunPlan(
            mtu,
            listOfNotNull("$IPV4/30", if (ipv6) "$IPV6/126" else null),
            listOfNotNull(DNS4, if (ipv6) DNS6 else null),
            congestion,
        )
        requireNotNull(candidate).start(platformHost, plan) {
            val pfd = Builder()
                .setSession("FlClash Concord")
                .setMtu(mtu)
                .setBlocking(false)
                .addAddress(IPV4, 30)
                .addDnsServer(DNS4)
                .addRoute("0.0.0.0", 0)
                .apply {
                    if (ipv6) addAddress(IPV6, 126).addDnsServer(DNS6).addRoute("::", 0)
                    if (Build.VERSION.SDK_INT >= 29) setMetered(false)
                }
                .establish() ?: error("VPN not established")
            object : ConcordTunnelLease {
                override fun detachFd(): Int = pfd.detachFd()
                override fun close() = pfd.close()
            }
        }
        running = true
        promote("Concord VPN is running")
    }

    private val platformHost = object : PlatformHost {
        override fun protect(fd: Int): Boolean = this@ConcordVpnService.protect(fd)
        override fun resolveUid(protocol: Int, source: String, target: String): Int =
            runCatching {
                if (Build.VERSION.SDK_INT < 29) return -1
                getSystemService(ConnectivityManager::class.java)
                    ?.getConnectionOwnerUid(protocol, endpoint(source), endpoint(target)) ?: -1
            }.getOrDefault(-1)
        override fun resolvePackage(uid: Int): String = packageManager.getPackagesForUid(uid)?.firstOrNull().orEmpty()
    }

    private fun endpoint(value: String): InetSocketAddress {
        val address = URI("tcp://$value")
        require(address.port in 0..65535)
        val literal = requireNotNull(address.host).removeSurrounding("[", "]")
        return InetSocketAddress(InetAddresses.parseNumericAddress(literal), address.port)
    }

    private fun inPrivateProcess(): Boolean =
        Build.VERSION.SDK_INT >= 28 && Application.getProcessName() == "$packageName:concord"

    private fun scheduleExit() {
        check(inPrivateProcess())
        main.postDelayed({ Process.killProcess(Process.myPid()) }, 100)
    }

    private fun retireLocked() {
        check(inPrivateProcess())
        if (retiring) return
        retiring = true
        running = false
        val token = owner
        val notify = death
        if (token != null && notify != null) runCatching { token.unlinkToDeath(notify, 0) }
        // A blocked native stop must not leave its descriptors in a process the app thinks is gone.
        main.postDelayed({ Process.killProcess(Process.myPid()) }, 3000)
        try {
            candidate?.close()
        } finally {
            candidate = null
            runCatching { home?.deleteRecursively() }
            home = null
            scheduleExit()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun retireAsync() {
        try {
            worker.execute { synchronized(lock) { if (owner != null) runCatching(::retireLocked) } }
        } catch (_: RejectedExecutionException) {
            if (inPrivateProcess()) scheduleExit()
        }
    }

    private fun promote(status: String) {
        check(inPrivateProcess() && !retiring)
        val manager = requireNotNull(getSystemService(NotificationManager::class.java))
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "FlClash Concord VPN", NotificationManager.IMPORTANCE_LOW))
        val stop = PendingIntent.getService(
            this, 0, ConcordVpnControl.serviceIntent(this, ConcordVpnControl.STOP_ACTION),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        startForeground(
            76,
            Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_service)
                .setContentTitle("FlClash")
                .setContentText(status)
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .addAction(Notification.Action.Builder(null, "Stop", stop).build())
                .build(),
        )
    }

    override fun onBind(intent: Intent): IBinder? =
        if (intent.action == ConcordVpnControl.BIND && inPrivateProcess()) broker else super.onBind(intent)

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ConcordVpnControl.FOREGROUND -> {
                if (inPrivateProcess() && !retiring) promote(if (running) "Concord VPN is running" else "Starting Concord")
            }
            ConcordVpnControl.STOP_ACTION -> retireAsync()
            else -> stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    override fun onRevoke() = retireAsync()

    override fun onDestroy() {
        retireAsync()
        worker.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val MAX_CONFIG = 16 * 1024 * 1024
        const val CHANNEL = "flclash_concord_vpn"
        const val IPV4 = "198.18.0.1"
        const val DNS4 = "198.18.0.2"
        const val IPV6 = "fdfe:dcba:9876::1"
        const val DNS6 = "fdfe:dcba:9876::2"
    }
}
