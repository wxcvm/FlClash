package com.follow.clash.service

import java.net.Inet6Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketException

internal class ConcordPhysicalNetwork<N : Any>(
    private val publish: (List<String>, Boolean) -> Boolean,
    private val interfaceIndex: (String) -> Int? = ::physicalInterfaceIndex,
) : AutoCloseable {
    private var current: N? = null
    private var published: N? = null
    private var servers: List<String>? = null
    private var closed = false

    @Synchronized
    fun available(network: N) {
        if (!closed) current = network
    }

    @Synchronized
    fun linkChanged(network: N, addresses: List<InetAddress>, interfaceName: String?) {
        if (closed || network != current) return
        val scope = if (addresses.any { it is Inet6Address && it.isLinkLocalAddress }) {
            interfaceName?.takeIf { it.isNotBlank() }?.let(interfaceIndex)?.takeIf { it > 0 }
        } else null
        val dns = addresses.mapNotNull { resolverSocket(it, scope) }.distinct()
        if (published == network && dns == servers) return
        if (publish(dns, published != null && published != network)) {
            published = network
            servers = dns
        }
    }

    @Synchronized
    fun lost(network: N) {
        if (closed || network != current) return
        current = null
        servers = null
        publish(emptyList(), false)
    }

    @Synchronized
    override fun close() {
        closed = true
        current = null
        published = null
        servers = null
    }
}

private fun physicalInterfaceIndex(name: String): Int? = try {
    NetworkInterface.getByName(name)?.index
} catch (_: SocketException) {
    null
} catch (_: SecurityException) {
    null
}

private fun resolverSocket(address: InetAddress, interfaceIndex: Int?): String? {
    val host = address.hostAddress ?: return null
    if (address !is Inet6Address) return "$host:53"
    val literal = host.substringBefore('%')
    if (!address.isLinkLocalAddress) return "[$literal]:53"
    // Concord parses these endpoints as Rust SocketAddr, which requires a numeric scope.
    val zone = interfaceIndex ?: address.scopeId.takeIf { it > 0 } ?: return null
    return "[$literal%$zone]:53"
}
