package com.follow.clash.service

import android.content.Context
import android.content.Intent
import android.os.IBinder
import android.os.DeadObjectException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import android.os.Parcel
import android.os.ParcelFileDescriptor
import java.io.File

/** Internal app-to-VPN-process protocol. No native classes cross the Binder boundary. */
object SingBoxVpnControl {
    internal const val TOKEN = "com.follow.clash.service.SingBoxVpn"
    internal const val BIND = "$TOKEN.BIND"
    internal const val FOREGROUND = "$TOKEN.FOREGROUND"
    internal const val STOP_ACTION = "$TOKEN.STOP"
    internal const val VALIDATE = IBinder.FIRST_CALL_TRANSACTION
    internal const val START = VALIDATE + 1
    internal const val STOP = VALIDATE + 2
    internal const val STATUS = VALIDATE + 3
    internal const val RESET = VALIDATE + 4
    internal const val SNAPSHOT = VALIDATE + 5
    internal const val SELECT = VALIDATE + 6
    internal const val URL_TEST = VALIDATE + 7
    internal const val QUALITY_START = VALIDATE + 8
    internal const val QUALITY_STATUS = VALIDATE + 9
    internal const val QUALITY_CANCEL = VALIDATE + 10
    internal const val STATUS_SNAPSHOT = VALIDATE + 11
    internal const val PID = VALIDATE + 12
    internal const val CONCORD = VALIDATE + 13

    fun isAvailable(context: Context): Boolean = IsolatedSingBoxRuntime.isPackaged(context)

    fun concordAvailable(context: Context): Boolean =
        android.os.Build.VERSION.SDK_INT >= 29 &&
            listOf("libconcord.so", "libcore_jni.so", "libconcord_tsnet.so").all {
                File(context.applicationInfo.nativeLibraryDir, it).isFile
            }

    fun supports(context: Context, profile: File): Boolean =
        if (isConcord(profile)) concordAvailable(context) else isAvailable(context)

    fun isConcord(profile: File): Boolean = profile.name == "concord.json"

    fun bindIntent(context: Context): Intent =
        Intent(context, SingBoxVpnService::class.java).setAction(BIND)

    fun foregroundIntent(context: Context): Intent =
        Intent(context, SingBoxVpnService::class.java).setAction(FOREGROUND)

    /** Invoke on a background dispatcher; configuration is never copied into Binder strings. */
    fun validate(remote: IBinder, profile: File, owner: IBinder) = configCall(remote, VALIDATE, profile, owner)
    fun start(remote: IBinder, owner: IBinder, options: String?) {
        call(remote, START) { it.writeStrongBinder(owner); it.writeString(options) }
    }

    /** A successful stop means the old process is dead, not just unbound. */
    fun stop(remote: IBinder, owner: IBinder) {
        val dead = CountDownLatch(1)
        val recipient = IBinder.DeathRecipient { dead.countDown() }
        try {
            remote.linkToDeath(recipient, 0)
        } catch (_: DeadObjectException) {
            return
        }
        try {
            try {
                call(remote, STOP) { it.writeStrongBinder(owner) }
            } catch (_: DeadObjectException) {
                return
            }
            check(dead.await(5, TimeUnit.SECONDS) || !remote.isBinderAlive) {
                "Native VPN process did not exit; retry stop before switching"
            }
        } finally {
            try { remote.unlinkToDeath(recipient, 0) } catch (_: NoSuchElementException) { /* already dead */ }
        }
    }
    fun resetNetwork(remote: IBinder) { call(remote, RESET) }
    fun isRunning(remote: IBinder): Boolean = call(remote, STATUS) != 0
    fun pid(remote: IBinder): Int = call(remote, PID)

    fun startQuality(remote: IBinder, tag: String) { call(remote, QUALITY_START) { it.writeString(tag) } }
    fun qualitySnapshot(remote: IBinder): String = transact(remote, QUALITY_STATUS) { it.readString().orEmpty() }
    fun cancelQuality(remote: IBinder) { call(remote, QUALITY_CANCEL) }

    fun concord(remote: IBinder, context: Context, method: String, argument: String): String {
        require(argument.length <= 100_000)
        val response = File.createTempFile("concord-", ".reply", context.cacheDir)
        try {
            ParcelFileDescriptor.open(response, ParcelFileDescriptor.MODE_WRITE_ONLY).use { fd ->
                call(remote, CONCORD) {
                    it.writeString(method)
                    it.writeString(argument)
                    fd.writeToParcel(it, 0)
                }
            }
            return response.readText()
        } finally {
            response.delete()
        }
    }

    fun statusSnapshot(remote: IBinder): String = transact(remote, STATUS_SNAPSHOT) { it.readString().orEmpty() }
    fun snapshot(remote: IBinder): String = transact(remote, SNAPSHOT) { it.readString().orEmpty() }
    fun selectOutbound(remote: IBinder, group: String, tag: String, expectedGeneration: Long) {
        call(remote, SELECT) { it.writeString(group); it.writeString(tag); it.writeLong(expectedGeneration) }
    }
    fun testOutbound(remote: IBinder, tag: String) {
        call(remote, URL_TEST) { it.writeString(tag) }
    }

    private fun configCall(remote: IBinder, code: Int, profile: File, owner: IBinder) {
        ParcelFileDescriptor.open(profile, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
            call(remote, code) { it.writeStrongBinder(owner); it.writeInt(if (isConcord(profile)) 1 else 0); descriptor.writeToParcel(it, 0) }
        }
    }

    private fun call(remote: IBinder, code: Int, write: (Parcel) -> Unit = {}): Int =
        transact(remote, code, write) { it.readInt() }

    private fun <T> transact(remote: IBinder, code: Int, write: (Parcel) -> Unit = {}, read: (Parcel) -> T): T {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        try {
            data.writeInterfaceToken(TOKEN)
            write(data)
            check(remote.transact(code, data, reply, 0)) { "sing-box VPN command was rejected" }
            reply.readException()
            return read(reply)
        } finally {
            data.recycle()
            reply.recycle()
        }
    }
}
