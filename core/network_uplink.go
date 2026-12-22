package core

import (
	"net/netip"
	"runtime"
	"strings"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

type uplinkObservation struct {
	offline bool
	index   int
	gateway netip.Addr
	address netip.Addr
}

// Guarded by configMu. Retain the last usable lease through the DHCP gap.
var desktopUplink uplinkObservation

func observeDesktopUplink() uplinkObservation {
	if runtime.GOOS != "windows" {
		return uplinkObservation{}
	}
	snapshot := readHostNetworkSnapshot()
	configMu.Lock()
	device := listener.GetTunConf().Device
	configMu.Unlock()
	return classifyUplink(snapshot, device)
}

func classifyUplink(s NetworkSnapshot, tun string) uplinkObservation {
	if s.State != "observed" || len(s.Interfaces) == 0 {
		return uplinkObservation{}
	}
	result := uplinkObservation{offline: true}
	var best, onLinkMetric uint64
	var ambiguous, onLink bool
	for _, route := range s.Routes {
		if route.Prefix != "0.0.0.0/0" && route.Prefix != "::/0" {
			continue
		}
		for _, iface := range s.Interfaces {
			if iface.Index != route.InterfaceIndex || !iface.Up || (tun != "" && strings.EqualFold(iface.Name, tun)) {
				continue
			}
			for _, raw := range iface.Addresses {
				prefix, err := netip.ParsePrefix(raw)
				if err != nil {
					return uplinkObservation{}
				}
				addr := prefix.Addr().Unmap()
				if !addr.IsGlobalUnicast() || addr.Is4() != (route.Prefix == "0.0.0.0/0") {
					continue
				}
				result.offline = false
				if !addr.Is4() {
					continue
				}
				gateway, err := netip.ParseAddr(route.NextHop)
				if err != nil || !gateway.Is4() {
					return uplinkObservation{}
				}
				if gateway.IsUnspecified() {
					if !onLink || route.Metric < onLinkMetric {
						onLink, onLinkMetric = true, route.Metric
					}
					continue
				}
				next := uplinkObservation{index: iface.Index, gateway: gateway, address: addr}
				if !result.address.IsValid() || route.Metric < best {
					result, best, ambiguous = next, route.Metric, false
				} else if route.Metric == best && result != next {
					ambiguous = true
				}
			}
		}
	}
	if ambiguous || (onLink && (!result.address.IsValid() || onLinkMetric <= best)) ||
		(result.offline && hasUnroutedIPv6(s.Interfaces, tun)) {
		return uplinkObservation{}
	}
	return result
}

func hasUnroutedIPv6(interfaces []NetworkInterfaceSnapshot, tun string) bool {
	for _, iface := range interfaces {
		if !iface.Up || (tun != "" && strings.EqualFold(iface.Name, tun)) {
			continue
		}
		for _, raw := range iface.Addresses {
			prefix, err := netip.ParsePrefix(raw)
			if err != nil {
				continue
			}
			addr := prefix.Addr().Unmap()
			if addr.Is6() && addr.IsGlobalUnicast() {
				return true
			}
		}
	}
	return false
}

func (last *uplinkObservation) changed(next uplinkObservation) bool {
	if !next.address.IsValid() {
		return false
	}
	changed := last.address.IsValid() && *last != next
	*last = next
	return changed
}

func desktopUplinkMoved(next uplinkObservation) bool {
	if !next.address.IsValid() {
		return false
	}
	configMu.Lock()
	defer configMu.Unlock()
	return desktopUplink.address.IsValid() && desktopUplink != next
}

func applyDesktopUplink(next uplinkObservation) {
	if !next.address.IsValid() {
		return
	}
	configMu.Lock()
	defer configMu.Unlock()
	if !isRunning.Load() || !desktopUplink.changed(next) ||
		currentConfig == nil || currentConfig.General == nil || currentConfig.General.Interface != "" {
		return
	}
	count := resetIdleSharedTransports(statistic.DefaultManager.Range)
	log.Infoln("[Network recovery] changed uplink; refreshed %d idle shared transports", count)
}

func resetIdleSharedTransports(list func(func(statistic.Tracker) bool)) int {
	busy := make(map[string]bool)
	list(func(t statistic.Tracker) bool {
		info := t.Info()
		if info == nil || len(info.Chain) == 0 {
			return true
		}
		for _, name := range info.Chain {
			busy[name] = true
		}
		return true
	})
	return resetMatchingOutbounds(func(p constant.Proxy) bool {
		if busy[p.Name()] || (p.Type() != constant.Hysteria2 && p.Type() != constant.Tuic) {
			return false
		}
		info := p.ProxyInfo()
		return info.Interface == "" && info.DialerProxy == ""
	})
}
