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
	result := NetworkSnapshot{State: "inconclusive", TunRouteState: "inconclusive"}
	interfaces, err := net.Interfaces()
	if err != nil {
		return result
	}
	for _, iface := range interfaces {
		addresses, err := iface.Addrs()
		if err != nil {
			return result
		}
		item := NetworkInterfaceSnapshot{Index: iface.Index, Name: iface.Name, Up: iface.Flags&net.FlagUp != 0, MTU: iface.MTU}
		for _, address := range addresses {
			item.Addresses = append(item.Addresses, address.String())
		}
		result.Interfaces = append(result.Interfaces, item)
	}
	var table *windows.MibIpForwardTable2
	if err := windows.GetIpForwardTable2(windows.AF_UNSPEC, &table); err != nil || table == nil {
		return result
	}
	defer windows.FreeMibTable(unsafe.Pointer(table))
	metrics := make(map[[2]uint32]uint32)
	for _, row := range table.Rows() {
		address, nextHop := sockaddrAddress(&row.DestinationPrefix.Prefix), sockaddrAddress(&row.NextHop)
		if !address.IsValid() || int(row.DestinationPrefix.PrefixLength) > address.BitLen() {
			continue
		}
		key := [2]uint32{uint32(row.DestinationPrefix.Prefix.Family), row.InterfaceIndex}
		metric, ok := metrics[key]
		if !ok {
			iface := windows.MibIpInterfaceRow{Family: row.DestinationPrefix.Prefix.Family, InterfaceLuid: row.InterfaceLuid, InterfaceIndex: row.InterfaceIndex}
			if windows.GetIpInterfaceEntry(&iface) != nil {
				return result
			}
			metric = iface.Metric
			metrics[key] = metric
		}
		result.Routes = append(result.Routes, NetworkRouteSnapshot{
			Prefix:         netip.PrefixFrom(address, int(row.DestinationPrefix.PrefixLength)).Masked().String(),
			InterfaceIndex: int(row.InterfaceIndex), NextHop: nextHop.String(), Metric: uint64(row.Metric) + uint64(metric),
		})
	}
	result.State = "observed"
	return result
}
