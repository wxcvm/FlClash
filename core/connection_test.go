package core

import (
	"io"
	"net"
	"testing"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/adapter/provider"
	"github.com/metacubex/mihomo/constant"
	cp "github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

func TestProxyOnlyTrafficLeavesOutADirectProxyOfAnyName(t *testing.T) {
	direct := outbound.NewDirectWithOption(outbound.DirectOption{Name: "直连"})
	reject := outbound.NewRejectWithOption(outbound.RejectOption{Name: "HK"})
	tunnel.UpdateProxies(map[string]constant.Proxy{
		"直连": adapter.NewProxy(direct),
		"HK": adapter.NewProxy(reject),
	}, nil)
	t.Cleanup(func() { tunnel.UpdateProxies(nil, nil) })

	for _, test := range []struct {
		outbound constant.ProxyAdapter
		proxied  int64
	}{
		{direct, 0},
		{reject, 5},
	} {
		statistic.DefaultManager.ResetStatistic()
		local, remote := net.Pipe()
		go func() { _, _ = io.Copy(io.Discard, remote) }()
		tracker := statistic.NewTCPTracker(
			outbound.NewConn(local, test.outbound),
			statistic.DefaultManager,
			&constant.Metadata{},
			nil,
			0,
			0,
			true,
		)

		if _, err := tracker.Write([]byte("hello")); err != nil {
			t.Fatalf("write through %s: %v", test.outbound.Name(), err)
		}
		_ = tracker.Close()
		_ = remote.Close()

		all, _ := statistic.DefaultManager.TotalTraffic(false)
		proxied, _ := statistic.DefaultManager.TotalTraffic(true)
		if all != 5 || proxied != test.proxied {
			t.Errorf("%s: total %d, proxied %d; want 5 and %d", test.outbound.Name(), all, proxied, test.proxied)
		}
	}
	statistic.DefaultManager.ResetStatistic()
}

func TestNetworkChangeResetsResolverAndInvalidatesProbes(t *testing.T) {
	previous := resetNetworkResolver
	called := 0
	resetNetworkResolver = func() { called++ }
	t.Cleanup(func() { resetNetworkResolver = previous })
	beforeEpoch, beforeVersion := routeStamp()

	handleNetworkChanged()

	if called != 1 {
		t.Errorf("resolver resets = %d, want 1", called)
	}
	afterEpoch, afterVersion := routeStamp()
	if afterEpoch <= beforeEpoch || afterVersion <= beforeVersion {
		t.Errorf("network change failed to advance route from (%d, %d) to (%d, %d)", beforeEpoch, beforeVersion, afterEpoch, afterVersion)
	}
}

func TestPassiveNetworkChangeWaitsForRecovery(t *testing.T) {
	previous := resetNetworkResolver
	reset := make(chan struct{})
	done := make(chan struct{})
	resetNetworkResolver = func() { close(reset) }
	t.Cleanup(func() { resetNetworkResolver = previous })

	networkResetMu.Lock()
	go func() {
		handleNetworkChanged()
		close(done)
	}()
	select {
	case <-reset:
		networkResetMu.Unlock()
		<-done
		t.Fatal("passive DNS reset interrupted recovery")
	case <-time.After(50 * time.Millisecond):
		networkResetMu.Unlock()
	}
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("passive DNS reset did not resume")
	}
	select {
	case <-reset:
	default:
		t.Fatal("resolver was not reset")
	}
}

func TestNetworkChangeInvalidatesRecoveryHealth(t *testing.T) {
	previousRunning := isRunning.Load()
	previousReset := resetNetworkResolver
	t.Cleanup(func() {
		cancelRecoveryHealth()
		setRunning(previousRunning)
		resetNetworkResolver = previousReset
	})
	setRunning(true)
	resetNetworkResolver = func() {}
	epoch, version := routeStamp()
	recoveryHealthMu.Lock()
	recoveryHealth = NetworkHealthSnapshot{
		State: "reachable", CoreEpoch: epoch, RouteVersion: version,
	}
	recoveryHealthMu.Unlock()
	handleNetworkChanged()
	if got := handleNetworkHealth(); got.State != "idle" {
		t.Fatalf("previous network health survived network change: %+v", got)
	}
}

func TestStopListenerClosesTrackedConnections(t *testing.T) {
	previous := isRunning.Load()
	t.Cleanup(func() { isRunning.Store(previous) })
	setRunning(true)
	tracker := newPipeTracker(t)
	if statistic.DefaultManager.Get(tracker.ID()) == nil {
		t.Fatal("test connection was not tracked")
	}
	handleStopListener()
	if isRunning.Load() {
		t.Fatal("listener still running after stop")
	}
	if statistic.DefaultManager.Get(tracker.ID()) != nil {
		t.Fatal("stopped listener retained a live connection")
	}
	if _, err := tracker.Write([]byte("closed")); err == nil {
		t.Fatal("stopped listener left the tracked socket open")
	}
}

func TestExplicitConnectionResetWaitsForResolver(t *testing.T) {
	previous := resetNetworkResolver
	entered := make(chan struct{})
	release := make(chan struct{})
	done := make(chan struct{})
	resetNetworkResolver = func() {
		close(entered)
		<-release
	}
	t.Cleanup(func() { resetNetworkResolver = previous })
	go func() {
		handleResetConnections()
		close(done)
	}()
	select {
	case <-entered:
	case <-time.After(5 * time.Second):
		close(release)
		t.Fatal("resolver reset was not invoked")
	}
	select {
	case <-done:
		close(release)
		t.Fatal("reset returned before DNS transports were reset")
	default:
	}
	close(release)
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("reset did not finish")
	}
}

func TestListenerTransitionsResetResolverSynchronously(t *testing.T) {
	previous := resetNetworkResolver
	previousRunning := isRunning.Load()
	previousConfig := currentConfig
	calls := 0
	resetNetworkResolver = func() { calls++ }
	currentConfig = nil
	t.Cleanup(func() {
		resetNetworkResolver = previous
		currentConfig = previousConfig
		setRunning(previousRunning)
	})
	handleStartListener()
	if calls != 1 {
		t.Fatalf("start returned after %d DNS resets, want 1", calls)
	}
	handleStopListener()
	if calls != 2 {
		t.Fatalf("stop returned after %d DNS resets, want 2", calls)
	}
}

type resettableOutbound struct {
	constant.ProxyAdapter
	resets int
}

func (o *resettableOutbound) ResetNetwork() { o.resets++ }

func TestResetNetworkResetsOutboundsThatShareAConnection(t *testing.T) {
	shared := &resettableOutbound{ProxyAdapter: outbound.NewRejectWithOption(outbound.RejectOption{Name: "WG"})}
	tunnel.UpdateProxies(map[string]constant.Proxy{
		"WG":     adapter.NewProxy(shared),
		"DIRECT": adapter.NewProxy(outbound.NewDirect()),
	}, nil)
	t.Cleanup(func() { tunnel.UpdateProxies(nil, nil) })

	handleResetNetwork()

	if shared.resets != 1 {
		t.Fatalf("ResetNetwork ran %d times, want 1", shared.resets)
	}
}

func TestResetNetworkResetsEveryProvidersNodeOfOneName(t *testing.T) {
	first := &resettableOutbound{ProxyAdapter: outbound.NewRejectWithOption(outbound.RejectOption{Name: "WG"})}
	second := &resettableOutbound{ProxyAdapter: outbound.NewRejectWithOption(outbound.RejectOption{Name: "WG"})}
	providerOf := func(name string, outbound *resettableOutbound) cp.ProxyProvider {
		proxies := []constant.Proxy{adapter.NewProxy(outbound)}
		pd, err := provider.NewCompatibleProvider(name, proxies, provider.NewHealthCheck(proxies, "", 0, 0, true, nil))
		if err != nil {
			t.Fatal(err)
		}
		return pd
	}
	tunnel.UpdateProxies(map[string]constant.Proxy{}, map[string]cp.ProxyProvider{
		"A": providerOf("A", first),
		"B": providerOf("B", second),
	})
	t.Cleanup(func() { tunnel.UpdateProxies(nil, nil) })

	handleResetNetwork()

	if first.resets != 1 || second.resets != 1 {
		t.Fatalf("ResetNetwork ran %d and %d times, want 1 each", first.resets, second.resets)
	}
}
