package com.follow.clash.plugins

data class NetworkLink(val network: Long, val addresses: Set<String>)

data class NetworkPath(
    val default: Long?,
    val link: NetworkLink?,
    val wifi: Boolean,
    val vpn: Boolean,
)

// Under a VPN the default network is the tunnel, which stays whatever switches underneath.
fun linkOf(vpn: Boolean, own: NetworkLink?, underlying: NetworkLink?, observed: NetworkLink?) =
    if (vpn) underlying ?: observed else own

// Android repeats the capabilities callback for signal strength and bandwidth estimates.
class NetworkReports(private val onChanged: (Map<String, Boolean>) -> Unit) {
    private var seen: Pair<NetworkPath, Boolean>? = null

    // A captive portal login changes nothing but validation, and what failed before it can pass now.
    fun offer(path: NetworkPath, validated: Boolean) {
        val previous = seen
        seen = path to validated
        if (previous?.first == path && (previous.second || !validated)) return
        onChanged(mapOf("wifi" to path.wifi, "vpn" to path.vpn))
    }

    fun reset() {
        seen = null
    }
}
