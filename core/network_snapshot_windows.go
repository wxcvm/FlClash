package core

import (
	"net"
	"net/netip"
	"unsafe"

	"golang.org/x/sys/windows"
)

func sockaddrAddress(raw *windows.RawSockaddrInet) netip.Addr {
	switch raw.Family {
	case windows.AF_INET:
		return netip.AddrFrom4((*windows.RawSockaddrInet4)(unsafe.Pointer(raw)).Addr)
	case windows.AF_INET6:
		return netip.AddrFrom16((*windows.RawSockaddrInet6)(unsafe.Pointer(raw)).Addr)
	}
	return netip.Addr{}
}

func readHostNetworkSnapshot() NetworkSnapshot {
	interfaces, err := net.Interfaces()
	if err != nil {
		return NetworkSnapshot{State: "inconclusive", TunRouteState: "inconclusive"}
	}
	return collectHostNetworkSnapshot(interfaces, (*net.Interface).Addrs, readWindowsRoutes)
}

func readWindowsRoutes() ([]NetworkRouteSnapshot, bool) {
	var table *windows.MibIpForwardTable2
	if err := windows.GetIpForwardTable2(windows.AF_UNSPEC, &table); err != nil || table == nil {
		return nil, false
	}
	defer windows.FreeMibTable(unsafe.Pointer(table))
	type interfaceMetric struct {
		value uint32
		known bool
	}
	metrics := make(map[[2]uint32]interfaceMetric)
	var routes []NetworkRouteSnapshot
	complete := true
	for _, row := range table.Rows() {
		address, nextHop := sockaddrAddress(&row.DestinationPrefix.Prefix), sockaddrAddress(&row.NextHop)
		if !address.IsValid() || int(row.DestinationPrefix.PrefixLength) > address.BitLen() {
			complete = false
			continue
		}
		key := [2]uint32{uint32(row.DestinationPrefix.Prefix.Family), row.InterfaceIndex}
		metric, ok := metrics[key]
		if !ok {
			iface := windows.MibIpInterfaceRow{Family: row.DestinationPrefix.Prefix.Family, InterfaceLuid: row.InterfaceLuid, InterfaceIndex: row.InterfaceIndex}
			metric.known = windows.GetIpInterfaceEntry(&iface) == nil
			metric.value = iface.Metric
			metrics[key] = metric
		}
		if !metric.known {
			complete = false
			continue
		}
		next := ""
		if nextHop.BitLen() == address.BitLen() {
			next = nextHop.String()
		} else {
			complete = false
		}
		routes = append(routes, NetworkRouteSnapshot{
			Prefix:         netip.PrefixFrom(address, int(row.DestinationPrefix.PrefixLength)).Masked().String(),
			InterfaceIndex: int(row.InterfaceIndex), NextHop: next, Metric: uint64(row.Metric) + uint64(metric.value),
		})
	}
	return routes, complete
}
