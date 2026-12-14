package com.follow.clash.service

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
