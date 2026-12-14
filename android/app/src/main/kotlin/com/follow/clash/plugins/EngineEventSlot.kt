package com.follow.clash.plugins

import java.util.concurrent.atomic.AtomicLong

internal class EngineEventSlot<T>(private val update: (T?) -> Result<Unit>) {
    private val latest = AtomicLong()
    private var owner: Long? = null

    fun claim(): Long = latest.incrementAndGet()

    fun invalidate(token: Long) { latest.compareAndSet(token, token + 1) }

    @Synchronized
    fun bind(token: Long, callback: T): Result<Unit> {
        if (token != latest.get()) return Result.failure(IllegalStateException("Engine replaced"))
        return update(callback).onSuccess { owner = token }
    }

    @Synchronized
    fun release(token: Long): Result<Unit> {
        if (owner != token) return Result.success(Unit)
        return update(null).onSuccess { owner = null }
    }
}
