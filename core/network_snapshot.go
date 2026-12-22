package core

import (
	"net"
	"net/netip"
	"strings"
	"time"

	"github.com/metacubex/mihomo/listener"
)

type NetworkInterfaceSnapshot struct {
	Index     int      `json:"index"`
	Name      string   `json:"name"`
	Up        bool     `json:"up"`
	MTU       int      `json:"mtu"`
	Addresses []string `json:"addresses"`
}

type NetworkRouteSnapshot struct {
	Prefix         string `json:"prefix"`
	InterfaceIndex int    `json:"interface-index"`
	NextHop        string `json:"next-hop"`
	Metric         uint64 `json:"metric"`
}

type NetworkSnapshot struct {
	State             string                     `json:"state"`
	CheckedAt         int64                      `json:"checked-at"`
	CoreEpoch         uint64                     `json:"core-epoch"`
	RouteVersion      uint64                     `json:"route-version"`
	Interfaces        []NetworkInterfaceSnapshot `json:"interfaces"`
	Routes            []NetworkRouteSnapshot     `json:"routes"`
	TunDevice         string                     `json:"tun-device,omitempty"`
	TunConfigured     bool                       `json:"tun-configured"`
	TunRouteState     string                     `json:"tun-route-state"`
	FakeIPRanges      []string                   `json:"fake-ip-ranges,omitempty"`
	TunPolicyCustom   bool                       `json:"tun-policy-custom"`
	TunExcludedRanges []string                   `json:"tun-excluded-ranges,omitempty"`
}

func collectHostNetworkSnapshot(
	interfaces []net.Interface,
	readAddresses func(*net.Interface) ([]net.Addr, error),
	readRoutes func() ([]NetworkRouteSnapshot, bool),
) NetworkSnapshot {
	result := NetworkSnapshot{State: "observed", TunRouteState: "inconclusive"}
	addressesComplete := true
	for _, iface := range interfaces {
		addresses, err := readAddresses(&iface)
		addressesComplete = addressesComplete && err == nil
		item := NetworkInterfaceSnapshot{Index: iface.Index, Name: iface.Name, Up: iface.Flags&net.FlagUp != 0, MTU: iface.MTU}
		for _, address := range addresses {
			item.Addresses = append(item.Addresses, address.String())
		}
		result.Interfaces = append(result.Interfaces, item)
	}
	routes, routesComplete := readRoutes()
	result.Routes = routes
	if !addressesComplete || !routesComplete {
		result.State = "partial"
		if len(result.Interfaces)+len(result.Routes) == 0 {
			result.State = "inconclusive"
		}
	}
	return result
}

func handleNetworkSnapshot() NetworkSnapshot {
	epoch, version := routeStamp()
	snapshot := readHostNetworkSnapshot()
	snapshot.CheckedAt = time.Now().UnixMilli()
	snapshot.CoreEpoch, snapshot.RouteVersion = epoch, version
	configMu.Lock()
	if cfg := currentConfig; cfg != nil && isRunning.Load() {
		snapshot.TunConfigured = cfg.General.Tun.Enable
		snapshot.TunDevice = listener.GetTunConf().Device
		tun := cfg.General.Tun
		snapshot.TunPolicyCustom = !tun.AutoRoute || len(tun.RouteAddress)+len(tun.RouteAddressSet)+len(tun.RouteExcludeAddressSet)+len(tun.Inet4RouteAddress)+len(tun.Inet6RouteAddress) > 0
		for _, prefixes := range [][]netip.Prefix{tun.RouteExcludeAddress, tun.Inet4RouteExcludeAddress, tun.Inet6RouteExcludeAddress} {
			for _, prefix := range prefixes {
				snapshot.TunExcludedRanges = append(snapshot.TunExcludedRanges, prefix.String())
			}
		}
		for _, prefix := range []netip.Prefix{cfg.DNS.FakeIPRange, cfg.DNS.FakeIPRange6} {
			if prefix.IsValid() {
				snapshot.FakeIPRanges = append(snapshot.FakeIPRanges, prefix.String())
			}
		}
	}
	configMu.Unlock()
	snapshot.TunRouteState = inspectSnapshotTunCoverage(snapshot)
	if e, v := routeStamp(); e != epoch || v != version {
		snapshot.State, snapshot.TunRouteState = "stale", "inconclusive"
	}
	return snapshot
}

func bestSnapshotRoute(routes []NetworkRouteSnapshot, address netip.Addr) *NetworkRouteSnapshot {
	var best *NetworkRouteSnapshot
	bits := -1
	ambiguous := false
	for i := range routes {
		row := &routes[i]
		prefix, err := netip.ParsePrefix(row.Prefix)
		if err != nil || !prefix.Contains(address) {
			continue
		}
		if best == nil || prefix.Bits() > bits || (prefix.Bits() == bits && row.Metric < best.Metric) {
			best, bits, ambiguous = row, prefix.Bits(), false
		} else if prefix.Bits() == bits && row.Metric == best.Metric && row.InterfaceIndex != best.InterfaceIndex {
			ambiguous = true
		}
	}
	if ambiguous {
		return nil
	}
	return best
}

func inspectSnapshotTunCoverage(snapshot NetworkSnapshot) string {
	if snapshot.State != "observed" || !snapshot.TunConfigured || snapshot.TunDevice == "" {
		return "inconclusive"
	}
	index := 0
	for _, iface := range snapshot.Interfaces {
		if strings.EqualFold(iface.Name, snapshot.TunDevice) && iface.Up {
			index = iface.Index
			break
		}
	}
	if index == 0 {
		return "adapter-missing"
	}
	if snapshot.TunPolicyCustom {
		return "policy-managed"
	}
	samples, escaped := 0, 0
	for _, value := range snapshot.FakeIPRanges {
		prefix, err := netip.ParsePrefix(value)
		if err != nil || prefix.Bits() > prefix.Addr().BitLen()-4 {
			continue
		}
		for _, address := range tunCoverageSamples(prefix) {
			excluded := false
			for _, value := range snapshot.TunExcludedRanges {
				if prefix, err := netip.ParsePrefix(value); err == nil && prefix.Contains(address) {
					excluded = true
					break
				}
			}
			if excluded {
				continue
			}
			row := bestSnapshotRoute(snapshot.Routes, address)
			if row == nil {
				return "inconclusive"
			}
			samples++
			if row.InterfaceIndex != index {
				escaped++
			}
		}
	}
	if samples == 0 {
		return "inconclusive"
	}
	if escaped > 0 {
		return "coverage-mismatch"
	}
	return "samples-covered"
}

func tunCoverageSamples(prefix netip.Prefix) []netip.Addr {
	if !prefix.IsValid() || prefix.Bits() > prefix.Addr().BitLen()-4 {
		return nil
	}
	near := prefix.Masked().Addr()
	for range 8 {
		near = near.Next()
	}
	bytes := append([]byte(nil), prefix.Masked().Addr().AsSlice()...)
	for bit := prefix.Bits(); bit < prefix.Addr().BitLen()-4; bit++ {
		bytes[bit/8] |= 1 << (7 - bit%8)
	}
	far, _ := netip.AddrFromSlice(bytes)
	for range 8 {
		far = far.Next()
	}
	if far == near || !prefix.Contains(far) {
		return []netip.Addr{near}
	}
	return []netip.Addr{near, far}
}
