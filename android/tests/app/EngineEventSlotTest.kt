package com.follow.clash.plugins

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class EngineEventSlotTest {
    @Test
    fun lateDetachAndInitNeverReplaceTheNewEngine() {
        val updates = mutableListOf<String?>()
        val slot = EngineEventSlot<String> { updates.add(it); Result.success(Unit) }
        val old = slot.claim()
        slot.bind(old, "first").getOrThrow()
        val next = slot.claim()
        slot.bind(next, "second").getOrThrow()
        slot.invalidate(old)
        slot.release(old).getOrThrow()
        assertTrue(slot.bind(old, "stale").isFailure)
        assertEquals(listOf("first", "second"), updates)
        slot.release(next).getOrThrow()
        slot.release(next).getOrThrow()
        slot.invalidate(next)
        assertTrue(slot.bind(next, "detached").isFailure)
        assertEquals(listOf("first", "second", null), updates)
    }
}
