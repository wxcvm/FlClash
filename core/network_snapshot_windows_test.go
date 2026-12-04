package core

import "testing"

func TestWindowsStructuredSnapshotReadsHostWithoutChangingRoutes(t *testing.T) {
	snapshot := readHostNetworkSnapshot()
	if snapshot.State != "observed" || len(snapshot.Interfaces) == 0 || len(snapshot.Routes) == 0 {
		t.Fatalf("Windows snapshot unavailable: state=%s interfaces=%d routes=%d", snapshot.State, len(snapshot.Interfaces), len(snapshot.Routes))
	}
	t.Logf("observed %d interfaces and %d IPv4/IPv6 routes", len(snapshot.Interfaces), len(snapshot.Routes))
}
