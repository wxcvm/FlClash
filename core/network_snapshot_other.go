//go:build !windows

package core

func readHostNetworkSnapshot() NetworkSnapshot {
	return NetworkSnapshot{State: "unsupported", TunRouteState: "inconclusive"}
}
