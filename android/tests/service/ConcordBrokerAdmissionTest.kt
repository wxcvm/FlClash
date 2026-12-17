package com.follow.clash.service

import org.junit.Assert.assertEquals
import org.junit.Test

class ConcordBrokerAdmissionTest {
    @Test
    fun vacantBrokerAllowsOnlyValidation() {
        for (code in ConcordVpnControl.VALIDATE..ConcordVpnControl.PID) {
            val want = if (code == ConcordVpnControl.VALIDATE) ConcordBrokerAdmission.ACCEPT else ConcordBrokerAdmission.REJECT
            assertEquals(want, concordBrokerAdmission(code, false, false, false, false))
        }
    }

    @Test
    fun completedPreflightAllowsOnlyTheInitialStart() {
        assertEquals(ConcordBrokerAdmission.REJECT, concordBrokerAdmission(ConcordVpnControl.START, true, false, false, false))
        assertEquals(ConcordBrokerAdmission.ACCEPT, concordBrokerAdmission(ConcordVpnControl.START, true, false, true, false))
        assertEquals(ConcordBrokerAdmission.REJECT, concordBrokerAdmission(ConcordVpnControl.START, true, false, true, true))
        assertEquals(ConcordBrokerAdmission.REJECT, concordBrokerAdmission(ConcordVpnControl.VALIDATE, true, false, true, true))
    }

    @Test
    fun retiringOwnerAcceptsOnlyAnIdempotentStopWait() {
        for (code in ConcordVpnControl.VALIDATE..ConcordVpnControl.PID) {
            val want = if (code == ConcordVpnControl.STOP) ConcordBrokerAdmission.RETIRING_STOP else ConcordBrokerAdmission.REJECT
            assertEquals(want, concordBrokerAdmission(code, true, true, true, false))
            assertEquals(ConcordBrokerAdmission.REJECT, concordBrokerAdmission(code, false, true, false, false))
        }
    }
}
