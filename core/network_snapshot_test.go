package core

import (
	"errors"
	"net"
	"net/netip"
	"testing"

	"github.com/metacubex/mihomo/config"
	LC "github.com/metacubex/mihomo/listener/config"
)

func TestSnapshotBestRouteUsesPrefixThenCombinedMetric(t *testing.T) {
	rows := []NetworkRouteSnapshot{
		{Prefix: "0.0.0.0/0", InterfaceIndex: 1, Metric: 1},
		{Prefix: "198.19.0.0/16", InterfaceIndex: 2, Metric: 50},
		{Prefix: "198.19.0.0/16", InterfaceIndex: 3, Metric: 60},
	}
	address := netip.MustParseAddr("198.19.0.8")
	if got := bestSnapshotRoute(rows, address); got == nil || got.InterfaceIndex != 2 {
		t.Fatalf("unexpected route: %+v", got)
	}
	rows[2].Metric = 50
	if bestSnapshotRoute(rows, address) != nil {
		t.Fatal("tied routes must be inconclusive")
	}
}

func TestTunRepairRequiresLostDefaultOwnedCoverage(t *testing.T) {
	tun := LC.Tun{Enable: true, Device: "owned", AutoRoute: true}
	cfg := &config.Config{General: &config.General{Inbound: config.Inbound{Tun: tun}}, DNS: &config.DNS{FakeIPRange: netip.MustParsePrefix("198.19.0.1/16")}}
	snapshot := NetworkSnapshot{State: "observed", Interfaces: []NetworkInterfaceSnapshot{{Index: 9, Name: "owned", Up: true}}, Routes: []NetworkRouteSnapshot{{Prefix: "0.0.0.0/0", InterfaceIndex: 1}}}
	if !tunCoverageLost(snapshot, cfg, tun) {
		t.Fatal("lost default coverage was not detected")
	}
	snapshot.Routes = append(snapshot.Routes, NetworkRouteSnapshot{Prefix: "198.19.0.0/16", InterfaceIndex: 2})
	if tunCoverageLost(snapshot, cfg, tun) {
		t.Fatal("another interface's explicit route authorized repair")
	}
	snapshot.Routes = snapshot.Routes[:1]
	cfg.General.Tun.RouteExcludeAddress = []netip.Prefix{netip.MustParsePrefix("198.19.0.0/16")}
	if tunCoverageLost(snapshot, cfg, tun) {
		t.Fatal("intentional exclusion authorized repair")
	}
	cfg.General.Tun.RouteExcludeAddress = nil
	snapshot.State = "inconclusive"
	if tunCoverageLost(snapshot, cfg, tun) {
		t.Fatal("failed snapshot authorized repair")
	}
}

func TestTunRepairMatchesOwnedAdapterCaseInsensitively(t *testing.T) {
	tun := LC.Tun{Enable: true, Device: "OWNED", AutoRoute: true}
	cfg := &config.Config{
		General: &config.General{Inbound: config.Inbound{Tun: tun}},
		DNS:     &config.DNS{FakeIPRange: netip.MustParsePrefix("198.19.0.1/16")},
	}
	snapshot := NetworkSnapshot{
		State:      "observed",
		Interfaces: []NetworkInterfaceSnapshot{{Index: 9, Name: "oWnEd", Up: true}},
		Routes: []NetworkRouteSnapshot{
			{Prefix: "0.0.0.0/0", InterfaceIndex: 1},
			{Prefix: "198.19.0.0/24", InterfaceIndex: 9},
		},
	}
	if !tunCoverageLost(snapshot, cfg, tun) {
		t.Fatal("mixed-case route was not attributed to the owned adapter")
	}
	snapshot.Routes[1].InterfaceIndex = 8
	if tunCoverageLost(snapshot, cfg, tun) {
		t.Fatal("another adapter's more-specific route authorized repair")
	}
}

func TestSnapshotTunCoverageUsesEffectiveRangesAndBothFamilies(t *testing.T) {
	snapshot := NetworkSnapshot{
		State: "observed", TunConfigured: true, TunDevice: "CustomTunnel",
		Interfaces:   []NetworkInterfaceSnapshot{{Index: 9, Name: "CustomTunnel", Up: true}},
		FakeIPRanges: []string{"198.19.0.1/16", "fd00:1234::1/64"},
		Routes: []NetworkRouteSnapshot{
			{Prefix: "198.19.0.0/16", InterfaceIndex: 9},
			{Prefix: "fd00:1234::/64", InterfaceIndex: 9},
		},
	}
	if got := inspectSnapshotTunCoverage(snapshot); got != "samples-covered" {
		t.Fatal(got)
	}
	snapshot.Routes[1].InterfaceIndex = 10
	if got := inspectSnapshotTunCoverage(snapshot); got != "coverage-mismatch" {
		t.Fatal(got)
	}
	snapshot.Routes = snapshot.Routes[:1]
	if got := inspectSnapshotTunCoverage(snapshot); got != "inconclusive" {
		t.Fatal(got)
	}
	snapshot.Interfaces[0].Up = false
	if got := inspectSnapshotTunCoverage(snapshot); got != "adapter-missing" {
		t.Fatal(got)
	}
	snapshot.State = "inconclusive"
	if got := inspectSnapshotTunCoverage(snapshot); got != "inconclusive" {
		t.Fatal(got)
	}
}

func TestSmallTunSubnetDoesNotPretendToVerifyCoverage(t *testing.T) {
	snapshot := NetworkSnapshot{State: "observed", TunConfigured: true, TunDevice: "tun", Interfaces: []NetworkInterfaceSnapshot{{Index: 1, Name: "tun", Up: true}}, FakeIPRanges: []string{"198.18.0.1/30"}}
	if got := inspectSnapshotTunCoverage(snapshot); got != "inconclusive" {
		t.Fatal(got)
	}
}

func TestHostSnapshotKeepsPartialInterfaceAndRouteEvidence(t *testing.T) {
	interfaces := []net.Interface{
		{Index: 4, Name: "unreadable", Flags: net.FlagUp},
		{Index: 7, Name: "wifi", Flags: net.FlagUp},
	}
	route := NetworkRouteSnapshot{Prefix: "0.0.0.0/0", InterfaceIndex: 7, NextHop: "192.0.2.1", Metric: 5}
	for _, tc := range []struct {
		name           string
		addressFailure bool
		routesComplete bool
		state          string
	}{
		{"complete", false, true, "observed"},
		{"address failure", true, true, "partial"},
		{"route failure", false, false, "partial"},
		{"address and route failures", true, false, "partial"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			snapshot := collectHostNetworkSnapshot(interfaces, func(iface *net.Interface) ([]net.Addr, error) {
				if iface.Index == 4 && tc.addressFailure {
					return nil, errors.New("addresses unavailable")
				}
				ip := &net.IPNet{IP: net.IPv4(192, 0, 2, 8), Mask: net.CIDRMask(24, 32)}
				return []net.Addr{ip}, nil
			}, func() ([]NetworkRouteSnapshot, bool) {
				return []NetworkRouteSnapshot{route}, tc.routesComplete
			})
			if snapshot.State != tc.state || len(snapshot.Interfaces) != 2 || len(snapshot.Routes) != 1 ||
				snapshot.Interfaces[0].Index != 4 || len(snapshot.Interfaces[1].Addresses) != 1 ||
				snapshot.Interfaces[1].Addresses[0] != "192.0.2.8/24" ||
				snapshot.Routes[0] != route {
				t.Fatalf("unexpected snapshot: %+v", snapshot)
			}
			snapshot.TunConfigured, snapshot.TunDevice = true, "wifi"
			if tc.state == "partial" && (inspectSnapshotTunCoverage(snapshot) != "inconclusive" ||
				classifyUplink(snapshot, "unreadable") != (uplinkObservation{})) {
				t.Fatal("partial evidence became an actionable diagnosis")
			}
		})
	}
}
