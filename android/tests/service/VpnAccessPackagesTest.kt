package com.follow.clash.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

class VpnAccessPackagesTest {
    private class MissingPackage : Exception()

    @Test
    fun staleEntriesDoNotStopLaterEntriesOrAddDuplicates() {
        val added = mutableListOf<String>()
        applyVpnAccessPackages<MissingPackage>(
            listOf("gone", "present", "present", "self"),
            requiredPackage = "self",
        ) {
            if (it == "gone") throw MissingPackage()
            added += it
        }
        assertEquals(listOf("present", "self"), added)
    }

    @Test
    fun requiredPackageAndUnrelatedExceptionsAreNotHidden() {
        val missing = MissingPackage()
        assertSame(missing, assertThrows(MissingPackage::class.java) {
            applyVpnAccessPackages<MissingPackage>(listOf("self"), requiredPackage = "self") {
                throw missing
            }
        })
        val denied = SecurityException()
        assertSame(denied, assertThrows(SecurityException::class.java) {
            applyVpnAccessPackages<MissingPackage>(listOf("present")) { throw denied }
        })
    }
}
