package core

import (
	"testing"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

func leaseSnapshot(address, gateway string) NetworkSnapshot {
	return NetworkSnapshot{
		State: "observed",
		Interfaces: []NetworkInterfaceSnapshot{
			{Index: 9, Name: "owned", Up: true, Addresses: []string{"198.18.0.1/30"}},
			{Index: 2, Name: "wifi", Up: true, Addresses: []string{address, "fe80::1/64"}},
		},
		Routes: []NetworkRouteSnapshot{
			{Prefix: "0.0.0.0/0", InterfaceIndex: 9, Metric: 1, NextHop: "198.18.0.2"},
			{Prefix: "0.0.0.0/0", InterfaceIndex: 2, Metric: 30, NextHop: gateway},
		},
	}
}

func TestLeaseChangeSurvivesDHCPGapAndRepeatedNotifications(t *testing.T) {
	var last uplinkObservation
	a := leaseSnapshot("192.168.1.7/24", "192.168.1.1")
	b := leaseSnapshot("192.168.2.7/24", "192.168.2.1")
	for i, tc := range []struct {
		s                NetworkSnapshot
		offline, changed bool
	}{
		{a, false, false}, {a, false, false},
		{leaseSnapshot("169.254.1.1/16", "192.168.1.1"), true, false},
		{NetworkSnapshot{State: "inconclusive"}, false, false},
		{b, false, true}, {b, false, false},
		{leaseSnapshot("192.168.2.7/24", "192.168.2.254"), false, true},
		{leaseSnapshot("192.168.2.8/24", "192.168.2.254"), false, true},
	} {
		got := classifyUplink(tc.s, "OWNED")
		if got.offline != tc.offline || last.changed(got) != tc.changed {
			t.Fatalf("event %d: %+v", i, got)
		}
	}
}

func TestUplinkRejectsAmbiguousOrIncompleteEvidence(t *testing.T) {
	s := leaseSnapshot("192.168.1.7/24", "192.168.1.1")
	s.Interfaces[1].Up = false
	if !classifyUplink(s, "owned").offline {
		t.Fatal("TUN alone was counted as uplink")
	}
	s.Interfaces[1].Up = true
	s.Interfaces[1].Addresses = append(s.Interfaces[1].Addresses, "192.168.1.9/24")
	if got := classifyUplink(s, "owned"); got != (uplinkObservation{}) {
		t.Fatalf("ambiguous address: %+v", got)
	}
	s.Interfaces[1].Addresses = []string{"2001:db8::1/64"}
	s.Routes = append(s.Routes, NetworkRouteSnapshot{Prefix: "::/0", InterfaceIndex: 2, NextHop: "fe80::2"})
	if got := classifyUplink(s, "owned"); got.offline || got.address.IsValid() {
		t.Fatalf("IPv6-only path: %+v", got)
	}
	s = leaseSnapshot("192.168.1.7/24", "192.168.1.1")
	s.Routes[0].Metric = 30
	if got := classifyUplink(s, ""); got != (uplinkObservation{}) {
		t.Fatalf("ECMP: %+v", got)
	}
}

func TestUplinkOnLinkDefaultDoesNotHideBetterIPv4Route(t *testing.T) {
	s := leaseSnapshot("192.0.2.7/24", "192.0.2.1")
	s.Interfaces[0].Name = "OwNeD"
	onLink := NetworkRouteSnapshot{Prefix: "0.0.0.0/0", InterfaceIndex: 2, NextHop: "0.0.0.0", Metric: 90}
	s.Routes = append([]NetworkRouteSnapshot{onLink}, s.Routes...)
	if got := classifyUplink(s, "owned"); got.index != 2 || got.gateway.String() != "192.0.2.1" {
		t.Fatalf("lost usable companion route: %+v", got)
	}
	for _, metric := range []uint64{1, 30} {
		s.Routes[0].Metric = metric
		if got := classifyUplink(s, "OWNED"); got != (uplinkObservation{}) {
			t.Fatalf("a preferred or tied on-link route yielded a lease: %+v", got)
		}
	}
	s.Routes = s.Routes[:2]
	if got := classifyUplink(s, "owned"); got != (uplinkObservation{}) {
		t.Fatalf("on-link default alone claimed an observed lease: %+v", got)
	}
}

func TestUplinkMalformedAddressOnlyMattersOnAnEligibleDefault(t *testing.T) {
	s := leaseSnapshot("192.0.2.7/24", "192.0.2.1")
	s.Interfaces = append(s.Interfaces, NetworkInterfaceSnapshot{
		Index: 3, Name: "unrelated", Up: true, Addresses: []string{"invalid"},
	})
	if got := classifyUplink(s, "owned"); got.index != 2 {
		t.Fatalf("irrelevant interface invalidated the lease: %+v", got)
	}
	s.Routes = append(s.Routes, NetworkRouteSnapshot{
		Prefix: "0.0.0.0/0", InterfaceIndex: 3, NextHop: "198.51.100.1", Metric: 5,
	})
	if got := classifyUplink(s, "owned"); got != (uplinkObservation{}) {
		t.Fatalf("malformed competing route yielded a lease: %+v", got)
	}
}

func TestUplinkMissingIPv6DefaultIsNotOffline(t *testing.T) {
	s := leaseSnapshot("169.254.1.7/16", "192.0.2.1")
	s.Interfaces[1].Addresses = append(s.Interfaces[1].Addresses, "2001:db8::2/64")
	if got := classifyUplink(s, "owned"); got != (uplinkObservation{}) {
		t.Fatalf("an incomplete IPv6 path was reported offline: %+v", got)
	}
	s.Interfaces[1].Addresses = []string{"169.254.1.7/16", "fe80::2/64"}
	if got := classifyUplink(s, "owned"); !got.offline {
		t.Fatalf("link-local only was not reported offline: %+v", got)
	}
}

type sharedTestOutbound struct {
	resettableOutbound
	kind constant.AdapterType
	info constant.ProxyInfo
}

func (p *sharedTestOutbound) Type() constant.AdapterType    { return p.kind }
func (p *sharedTestOutbound) ProxyInfo() constant.ProxyInfo { return p.info }

func installSharedTestOutbounds(t *testing.T) map[string]*sharedTestOutbound {
	t.Helper()
	nodes := map[string]*sharedTestOutbound{
		"idle":    {kind: constant.Hysteria2},
		"tuic":    {kind: constant.Tuic},
		"busy":    {kind: constant.Hysteria2},
		"pinned":  {kind: constant.Hysteria2, info: constant.ProxyInfo{Interface: "ethernet"}},
		"chained": {kind: constant.Tuic, info: constant.ProxyInfo{DialerProxy: "upstream"}},
		"other":   {kind: constant.WireGuard},
	}
	proxies := make(map[string]constant.Proxy)
	for name, p := range nodes {
		p.ProxyAdapter = outbound.NewRejectWithOption(outbound.RejectOption{Name: name})
		proxies[name] = adapter.NewProxy(p)
	}
	tunnel.UpdateProxies(proxies, nil)
	t.Cleanup(func() { tunnel.UpdateProxies(nil, nil) })
	return nodes
}

func TestUplinkRefreshLeavesTrackedAndExplicitPathsAlone(t *testing.T) {
	nodes := installSharedTestOutbounds(t)
	count := resetIdleSharedTransports(func(yield func(statistic.Tracker) bool) {
		yield(&recoveryTestTracker{info: &statistic.TrackerInfo{Chain: constant.Chain{"busy", "group"}}})
	})
	if count != 2 || nodes["idle"].resets != 1 || nodes["tuic"].resets != 1 {
		t.Fatalf("wrong transports refreshed: %d", count)
	}
	for _, key := range []string{"busy", "pinned", "chained", "other"} {
		if nodes[key].resets != 0 {
			t.Fatal("unexpected reset:", key)
		}
	}
}

func TestRecoveryDoesNotCloseConnectionsDuringLeaseLossOrHandover(t *testing.T) {
	nodes := installSharedTestOutbounds(t)
	oldConfig, oldRunning, oldPath, oldReset := currentConfig, isRunning.Load(), desktopUplink, resetNetworkResolver
	t.Cleanup(func() {
		currentConfig, desktopUplink, resetNetworkResolver = oldConfig, oldPath, oldReset
		setRunning(oldRunning)
	})
	currentConfig = &config.Config{General: &config.General{}}
	setRunning(true)
	resetNetworkResolver = func() {}
	desktopUplink = classifyUplink(leaseSnapshot("192.168.1.7/24", "192.168.1.1"), "owned")
	tracker := newPipeTracker(t)
	defer tracker.Close()
	recoverOnCurrentUplink(uplinkObservation{offline: true})
	if nodes["idle"].resets != 0 || statistic.DefaultManager.Get(tracker.ID()) == nil {
		t.Fatal("offline recovery closed a connection")
	}
	next := classifyUplink(leaseSnapshot("192.168.2.7/24", "192.168.2.1"), "owned")
	if !desktopUplinkMoved(next) {
		t.Fatal("stale verification was not superseded")
	}
	refreshDesktopNetwork(next)
	refreshDesktopNetwork(next)
	if nodes["idle"].resets != 1 || nodes["other"].resets != 0 || statistic.DefaultManager.Get(tracker.ID()) == nil {
		t.Fatal("passive change dropped a tracker or recycled the wrong outbound")
	}
}
