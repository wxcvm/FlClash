package core

import (
	"sync"
	"sync/atomic"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/dns"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

func handleGetTraffic(params TrafficParams) Traffic {
	up, down := statistic.DefaultManager.NowTraffic(params.OnlyProxy)
	return Traffic{Up: up, Down: down}
}

func handleGetTotalTraffic(params TrafficParams) Traffic {
	up, down := statistic.DefaultManager.TotalTraffic(params.OnlyProxy)
	return Traffic{Up: up, Down: down}
}

func handleResetTraffic() {
	statistic.DefaultManager.ResetStatistic()
}

func handleGetConnections() *connectionSnapshot {
	return newConnectionSnapshot(statistic.DefaultManager.Snapshot())
}

func handleGetConnectionCount() int {
	count := 0
	statistic.DefaultManager.Range(func(statistic.Tracker) bool {
		count++
		return true
	})
	return count
}

func handleCloseConnections() {
	statistic.DefaultManager.Range(func(c statistic.Tracker) bool {
		_ = c.Close()
		return true
	})
}

// Explicit DNS transport resets (including Android TUN reattachment) must
// complete before the caller publishes the new route or starts another dial.
// Serialize with config application, which replaces the resolver graph.
func handleResetConnections() {
	configMu.Lock()
	defer configMu.Unlock()
	resetNetworkResolver()
}

// A network change clears rather than waits out the TTLs: mihomo serves an
// expired entry once more before it refreshes it.
func handleClearDnsCache() {
	configMu.Lock()
	defer configMu.Unlock()
	dns.ClearAll()
}

// The pinned Mihomo ClearAll synchronously clears caches and resets each
// resolver transport once, including policy-only and bootstrap clients.
// Do not follow it with resolver.ResetConnection: that launches asynchronous
// duplicate resets and may close sockets opened on the new network.
var resetNetworkResolver = dns.ClearAll

// Guarded by configMu; a passive change invalidates pending selection checks.
var networkPathGeneration atomic.Uint64

// handleNetworkChanged is how the desktop host reports a new network, which
// Android's NetworkObserver reports through handleResetNetwork. The epoch
// moves so the probes left on the old network, which hang or were just
// closed, give up their slots and their answers.
func handleNetworkChanged() {
	networkResetMu.Lock()
	defer networkResetMu.Unlock()
	refreshDesktopNetwork(observeDesktopUplink())
}

func refreshDesktopNetwork(path uplinkObservation) {
	resetNetworkPath()
	applyDesktopUplink(path)
	bumpRouteEpoch()
}

// Caller holds networkResetMu so passive notifications cannot interrupt an
// outbound rebuild or invalidate its health check before it is published.
func resetNetworkPath() {
	cancelRecoveryHealth()
	configMu.Lock()
	defer configMu.Unlock()
	networkPathGeneration.Add(1)
	invalidateDelayTests()
	resetNetworkResolver()
}

var networkResetMu sync.Mutex

// Android dispatches recovery asynchronously. An older queued handover must
// not close connections again after a newer handover has superseded it.
var mobileNetworkResetSequence atomic.Uint64

func runNetworkReset(sequence uint64, reset func()) {
	networkResetMu.Lock()
	defer networkResetMu.Unlock()
	// Zero denotes an explicit host recovery, not a mobile notification.
	if sequence != 0 && sequence != mobileNetworkResetSequence.Load() {
		return
	}
	reset()
}

func handleResetNetwork() {
	runNetworkReset(0, func() {
		var path uplinkObservation
		if isRunning.Load() {
			path = observeDesktopUplink()
		}
		recoverOnCurrentUplink(path)
	})
}

func recoverOnCurrentUplink(path uplinkObservation) {
	if path.offline {
		log.Infoln("[Network recovery] uplink disappeared before recovery; preserving connections")
		return
	}
	if desktopUplinkMoved(path) {
		refreshDesktopNetwork(path)
		if isRunning.Load() {
			scheduleRecoveryHealth(false)
		}
		return
	}
	resetNetworkAndOutbounds()
}

func resetNetworkAndOutbounds() {
	handleCloseConnections()
	resetNetworkPath()
	reset := resetOutbounds()
	rebuilt := reset == 0 && reloadOutboundsOnNetworkChange()
	if !rebuilt {
		bumpRouteEpoch()
	}
	if isRunning.Load() {
		scheduleRecoveryHealth(rebuilt)
	}
}

type networkResetter interface{ ResetNetwork() }

// AllProxies keeps one proxy per name; providers may each hold one by that name.
func resetOutbounds() int {
	configMu.Lock()
	defer configMu.Unlock()
	return resetMatchingOutbounds(nil)
}

func resetMatchingOutbounds(eligible func(constant.Proxy) bool) int {
	reset := make(map[networkResetter]struct{})
	visit := func(proxy constant.Proxy) {
		if proxy == nil || (eligible != nil && !eligible(proxy)) {
			return
		}
		outbound, ok := proxy.Adapter().(networkResetter)
		if !ok {
			return
		}
		if _, done := reset[outbound]; done {
			return
		}
		reset[outbound] = struct{}{}
		outbound.ResetNetwork()
	}
	for _, proxy := range tunnel.AllProxies() {
		visit(proxy)
	}
	for _, provider := range tunnel.ProvidersSnapshot() {
		for _, proxy := range provider.Proxies() {
			visit(proxy)
		}
	}
	return len(reset)
}

// A connection that is already gone is closed as far as the host is concerned.
func handleCloseConnection(params IDParams) error {
	if c := statistic.DefaultManager.Get(params.ID); c != nil {
		_ = c.Close()
	}
	return nil
}
