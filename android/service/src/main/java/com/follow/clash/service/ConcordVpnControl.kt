package com.follow.clash.service

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.DeadObjectException
import android.os.IBinder
import android.os.Parcel
import android.os.ParcelFileDescriptor
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Private, same-app RPC. A read-only descriptor hands one config to the dedicated owner. */
object ConcordVpnControl {
    internal const val TOKEN = "com.follow.clash.service.ConcordVpn"
    internal const val BIND = "$TOKEN.BIND"
    internal const val FOREGROUND = "$TOKEN.FOREGROUND"
    internal const val STOP_ACTION = "$TOKEN.STOP"
    internal const val VALIDATE = IBinder.FIRST_CALL_TRANSACTION
    internal const val START = VALIDATE + 1
    internal const val STOP = VALIDATE + 2
    internal const val STATUS = VALIDATE + 3
    internal const val PID = VALIDATE + 4
    private const val SERVICE = "com.follow.clash.service.ConcordVpnService"

    private fun component(context: Context) = ComponentName(context, SERVICE)
    fun isAvailable(context: Context): Boolean = Build.VERSION.SDK_INT >= 29 &&
        try {
            context.packageManager.getServiceInfo(component(context), 0).let {
                it.enabled && !it.exported && it.processName == "${context.packageName}:concord" &&
                    it.permission == "android.permission.BIND_VPN_SERVICE"
            }
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }

    internal fun serviceIntent(context: Context, action: String) = Intent(action).setComponent(component(context))
    fun bindIntent(context: Context): Intent = serviceIntent(context, BIND)
    fun foregroundIntent(context: Context): Intent = serviceIntent(context, FOREGROUND)

    fun validate(remote: IBinder, owner: IBinder, profile: File) {
        ParcelFileDescriptor.open(profile, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
            call(remote, VALIDATE, owner) { fd.writeToParcel(it, 0) }
        }
    }

    fun start(remote: IBinder, owner: IBinder, ipv6: Boolean, mtu: Int, congestion: String?) {
        call(remote, START, owner) { it.writeInt(if (ipv6) 1 else 0); it.writeInt(mtu); it.writeString(congestion) }
    }

    fun stop(remote: IBinder, owner: IBinder) {
        val dead = CountDownLatch(1)
        val recipient = IBinder.DeathRecipient { dead.countDown() }
        try {
            remote.linkToDeath(recipient, 0)
        } catch (_: DeadObjectException) {
            return
        }
        try {
            try { call(remote, STOP, owner) } catch (_: DeadObjectException) { return }
            check(dead.await(5, TimeUnit.SECONDS) || !remote.isBinderAlive) {
                "Concord process did not exit; retry stop before switching"
            }
        } finally {
            runCatching { remote.unlinkToDeath(recipient, 0) }
        }
    }

    fun isRunning(remote: IBinder, owner: IBinder): Boolean = call(remote, STATUS, owner) == 1
    fun pid(remote: IBinder, owner: IBinder): Int = call(remote, PID, owner)

    private fun call(remote: IBinder, code: Int, owner: IBinder, write: (Parcel) -> Unit = {}): Int {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        try {
            data.writeInterfaceToken(TOKEN)
            data.writeStrongBinder(owner)
            write(data)
            check(remote.transact(code, data, reply, 0)) { "Concord VPN command rejected" }
            reply.readException()
            return reply.readInt()
        } finally {
            reply.recycle()
            data.recycle()
        }
    }
}
