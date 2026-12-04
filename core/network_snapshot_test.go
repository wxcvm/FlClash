package core

import (
	"github.com/metacubex/mihomo/config"
	LC "github.com/metacubex/mihomo/listener/config"
	"net/netip"
	"testing"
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
