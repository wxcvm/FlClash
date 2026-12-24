package com.follow.clash.service

import java.net.Inet6Address
import java.net.InetAddress

data class AssignedAddress(val address: InetAddress, val prefix: Int, val temporary: Boolean)

fun dialableAddresses(addresses: List<AssignedAddress>): Set<String> =
    addresses.mapNotNullTo(mutableSetOf()) { networkAddressKey(it.address, it.prefix, it.temporary) }

// Privacy addresses rotate within a prefix without changing the physical route.
internal fun networkAddressKey(address: InetAddress, prefix: Int, temporary: Boolean): String? {
    if (address.isLoopbackAddress || address.isLinkLocalAddress) return null
    val bytes = address.address
    if (temporary && address is Inet6Address && prefix in 0..128) {
        for (bit in prefix until 128) {
            val mask = (0x80 shr (bit % 8)).inv()
            bytes[bit / 8] = (bytes[bit / 8].toInt() and mask).toByte()
        }
    }
    return "${InetAddress.getByAddress(bytes).hostAddress}/$prefix"
}

// Prefer a usable network over a faster transport. Keep an unvalidated network
// as a fallback when validation is blocked or no validated network exists.
internal fun networkSelectionPriority(
    transportPriority: Int,
    validated: Boolean,
    hasDns: Boolean,
    losing: Boolean,
    linkReady: Boolean = true,
): Int = transportPriority +
    (if (linkReady) 0 else 200) +
    (if (validated) 0 else 40) +
    (if (hasDns) 0 else 25) +
    (if (losing) 100 else 0)

internal data class NetworkPath(
    val interfaceName: String?,
    val addresses: List<String>,
    val routes: List<String>,
    val dns: List<String>,
    val privateDnsActive: Boolean,
    val privateDnsName: String?,
    val mtu: Int = 0,
)

internal enum class NetworkChange {
    NONE,
    REFRESH,
    RESET,
}

// Runs on the NetworkObserver handler. Do not reset the core on initial
// availability or repeatedly while offline; reset once when service returns.
internal class NetworkHandoverTracker<T : Any> {
    var current: T? = null
        private set
    private var seenNetwork = false
    private var currentPath: NetworkPath? = null

    fun markLost(network: T) {
        if (current == network) {
            current = null
            currentPath = null
        }
    }

    fun update(next: T?, dnsReady: Boolean = true, path: NetworkPath? = null): NetworkChange {
        if (next != null && !dnsReady) return NetworkChange.NONE
        if (next == null) {
            current = null
            currentPath = null
            return NetworkChange.NONE
        }
        val previous = currentPath
        val change = when {
            !seenNetwork || (current == next && previous == path) -> NetworkChange.NONE
            current == next && previous != null && path != null &&
                path.preservesEstablishedPath(previous) -> NetworkChange.REFRESH
            else -> NetworkChange.RESET
        }
        current = next
        currentPath = path
        seenNetwork = true
        return change
    }
}

private fun NetworkPath.preservesEstablishedPath(previous: NetworkPath): Boolean =
    interfaceName == previous.interfaceName && mtu == previous.mtu && routes == previous.routes &&
        (addresses == previous.addresses ||
            (previous.addresses.isNotEmpty() && addresses.containsAll(previous.addresses)))
