package com.follow.clash.service

internal enum class ConcordBrokerAdmission { ACCEPT, RETIRING_STOP, REJECT }

/** Call only after checking same UID, interface token, and an exact matching claimed owner. */
internal fun concordBrokerAdmission(
    code: Int,
    hasOwner: Boolean,
    retiring: Boolean,
    hasCandidate: Boolean,
    running: Boolean,
): ConcordBrokerAdmission {
    if (retiring) {
        return if (hasOwner && code == ConcordVpnControl.STOP) ConcordBrokerAdmission.RETIRING_STOP
        else ConcordBrokerAdmission.REJECT
    }
    val allowed = when (code) {
        ConcordVpnControl.VALIDATE -> !hasOwner && !hasCandidate && !running
        ConcordVpnControl.START -> hasOwner && hasCandidate && !running
        ConcordVpnControl.STOP, ConcordVpnControl.STATUS, ConcordVpnControl.PID -> hasOwner
        else -> false
    }
    return if (allowed) ConcordBrokerAdmission.ACCEPT else ConcordBrokerAdmission.REJECT
}
