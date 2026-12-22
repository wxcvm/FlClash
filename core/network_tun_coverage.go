package core

import (
	"net/netip"
	"strings"

	"github.com/metacubex/mihomo/config"
	LC "github.com/metacubex/mihomo/listener/config"
)

func tunCoverageLost(snapshot NetworkSnapshot, cfg *config.Config, actual LC.Tun) bool {
	if cfg == nil || !actual.Enable || !cfg.General.Tun.Enable || !cfg.General.Tun.AutoRoute {
		return false
	}
	tun := cfg.General.Tun
	if len(tun.RouteAddress)+len(tun.RouteAddressSet)+len(tun.RouteExcludeAddressSet)+len(tun.Inet4RouteAddress)+len(tun.Inet6RouteAddress) > 0 {
		return false
	}
	snapshot.TunConfigured, snapshot.TunDevice = true, actual.Device
	snapshot.FakeIPRanges = nil
	for _, prefix := range []netip.Prefix{cfg.DNS.FakeIPRange, cfg.DNS.FakeIPRange6} {
		if prefix.IsValid() {
			snapshot.FakeIPRanges = append(snapshot.FakeIPRanges, prefix.String())
		}
	}
	if inspectSnapshotTunCoverage(snapshot) != "coverage-mismatch" {
		return false
	}
	for _, value := range snapshot.FakeIPRanges {
		prefix, _ := netip.ParsePrefix(value)
		if prefix.Bits() > prefix.Addr().BitLen()-4 {
			continue
		}
		for _, address := range tunCoverageSamples(prefix) {
			for _, excluded := range [][]netip.Prefix{tun.RouteExcludeAddress, tun.Inet4RouteExcludeAddress, tun.Inet6RouteExcludeAddress} {
				for _, exclude := range excluded {
					if exclude.Contains(address) {
						return false
					}
				}
			}
			row := bestSnapshotRoute(snapshot.Routes, address)
			if row == nil {
				return false
			}
			matched, err := netip.ParsePrefix(row.Prefix)
			if err != nil {
				return false
			}
			if matched.Bits() != 0 {
				isTun := false
				for _, iface := range snapshot.Interfaces {
					if iface.Index == row.InterfaceIndex && strings.EqualFold(iface.Name, actual.Device) {
						isTun = true
					}
				}
				if !isTun {
					return false
				}
			}
		}
	}
	return true
}

func windowsTunRouteCoverageMissing(cfg *config.Config, actual LC.Tun) bool {
	return tunCoverageLost(readHostNetworkSnapshot(), cfg, actual)
}
