package core

import (
	"runtime"
	"runtime/debug"
	"sync"
	"sync/atomic"
	"time"

	"github.com/metacubex/mihomo/adapter/inbound"
	"github.com/metacubex/mihomo/component/updater"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/constant/features"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

var (
	isInit     atomic.Bool
	isRunning  atomic.Bool
	sdkVersion atomic.Int32
)

func handleInit(params *InitParams) error {
	configMu.Lock()
	defer configMu.Unlock()
	sdkVersion.Store(int32(params.Version))
	constant.SetHomeDir(params.HomeDir)
	initOwnership(params.HomeDir)
	clearSpilledResponses()
	isInit.Store(true)
	return nil
}

func handleInitialized() bool {
	return isInit.Load()
}

func setRunning(running bool) {
	isRunning.Store(running)
}

func handleStartListener() {
	path := observeDesktopUplink()
	configMu.Lock()
	defer configMu.Unlock()
	if !isRunning.Load() {
		desktopUplink = path
	}
	setRunning(true)
	updateListeners(currentConfig)
	resetNetworkResolver()
	// A probe already out left before the TUN routes and over the DNS
	// connections just dropped, so its answer must not stand for this route.
	bumpRouteEpoch()
}

func handleStopListener() {
	configMu.Lock()
	defer configMu.Unlock()
	desktopUplink = uplinkObservation{}
	setRunning(false)
	cancelRecoveryHealth()
	listener.StopListener()
	// Closing inbound listeners alone does not close existing tracked
	// sessions. End them before releasing egress and DNS resources.
	handleCloseConnections()
	finishEgress()
	resetNetworkResolver()
	bumpRouteEpoch()
}

func updateListeners(cfg *config.Config) {
	if cfg == nil || !isRunning.Load() {
		return
	}
	general := cfg.General
	listener.PatchInboundListeners(cfg.Listeners, tunnel.Tunnel, true)

	listener.SetAllowLan(general.AllowLan)
	inbound.SetSkipAuthPrefixes(general.SkipAuthPrefixes)
	inbound.SetAllowedIPs(general.LanAllowedIPs)
	inbound.SetDisAllowedIPs(general.LanDisAllowedIPs)

	listener.SetBindAddress(general.BindAddress)
	listener.ReCreateHTTP(general.Port, tunnel.Tunnel)
	listener.ReCreateSocks(general.SocksPort, tunnel.Tunnel)
	listener.ReCreateRedir(general.RedirPort, tunnel.Tunnel)
	listener.ReCreateTProxy(general.TProxyPort, tunnel.Tunnel)
	listener.ReCreateMixed(general.MixedPort, tunnel.Tunnel)
	listener.ReCreateShadowSocks(general.ShadowSocksConfig, tunnel.Tunnel)
	listener.ReCreateVmess(general.VmessConfig, tunnel.Tunnel)
	listener.ReCreateTuic(general.TuicServer, tunnel.Tunnel)
	if !features.Android {
		listener.ReCreateTun(general.Tun, tunnel.Tunnel)
	}
	finishEgress()
}

func handleShutdown() {
	handleStopLog()
	stopRouteWatch()

	configMu.Lock()
	setRunning(false)
	cancelRecoveryHealth()
	listener.StopListener()
	finishEgress()
	updater.StopGeoUpdater()
	executor.Shutdown()
	currentConfig = nil
	isInit.Store(false)
	cancelLoadMemoryRelease()
	configMu.Unlock()

	handleForceGC()
}

func handleForceGC() {
	tunnel.InvalidateAllProxies()
	debug.FreeOSMemory()
}

// mihomo loads providers without waiting for them, so its own GC misses their decode buffers.
var (
	loadReleaseDelay  = 2 * time.Second
	releaseLoadMemory = debug.FreeOSMemory

	loadReleaseMu      sync.Mutex
	loadReleaseTimer   *time.Timer
	loadReleaseVersion uint64
	loadReleaseRunning bool
)

func scheduleLoadMemoryRelease() {
	loadReleaseMu.Lock()
	defer loadReleaseMu.Unlock()
	scheduleLoadMemoryReleaseLocked()
}

// AfterFunc.Reset may start a second callback while a previous one is still
// running. Replace pending timers and reject callbacks from older generations.
func scheduleLoadMemoryReleaseLocked() {
	loadReleaseVersion++
	version := loadReleaseVersion
	if loadReleaseTimer != nil {
		loadReleaseTimer.Stop()
	}
	loadReleaseTimer = time.AfterFunc(loadReleaseDelay, func() {
		loadReleaseMu.Lock()
		if version != loadReleaseVersion {
			loadReleaseMu.Unlock()
			return
		}
		if loadReleaseRunning {
			// A load finished during collection. Keep one pending release,
			// rather than start another full GC at the same time.
			scheduleLoadMemoryReleaseLocked()
			loadReleaseMu.Unlock()
			return
		}
		loadReleaseTimer = nil
		loadReleaseRunning = true
		release := releaseLoadMemory
		loadReleaseMu.Unlock()
		defer func() {
			loadReleaseMu.Lock()
			loadReleaseRunning = false
			loadReleaseMu.Unlock()
		}()
		release()
	})
}

func cancelLoadMemoryRelease() {
	loadReleaseMu.Lock()
	defer loadReleaseMu.Unlock()
	loadReleaseVersion++
	if loadReleaseTimer != nil {
		loadReleaseTimer.Stop()
		loadReleaseTimer = nil
	}
}

// HeapIdle still counts spans the runtime has already handed back to the OS,
// so the retained-but-unused figure subtracts HeapReleased.
func handleGetMemoryStats() MemoryStats {
	var stats runtime.MemStats
	runtime.ReadMemStats(&stats)
	return MemoryStats{
		Rss:          statistic.DefaultManager.Memory(),
		HeapInuse:    stats.HeapInuse,
		HeapIdle:     stats.HeapIdle - stats.HeapReleased,
		StackInuse:   stats.StackInuse,
		RuntimeOther: stats.MSpanInuse + stats.MCacheInuse + stats.BuckHashSys + stats.GCSys + stats.OtherSys,
	}
}
