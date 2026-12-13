package core

import (
	"context"
	"slices"
	"sync/atomic"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

const (
	delayTestConcurrency      = 50
	defaultTestURL            = "https://www.gstatic.com/generate_204"
	defaultDelayTestTimeout   = 5 * time.Second
	maxDelayTestTimeout       = 20 * time.Second
	delayTestAdmissionTimeout = time.Second
)

var (
	delayTestSlots = make(slots, delayTestConcurrency)
	delayTests     probeCallRegistry

	testURL                 atomic.Pointer[string]
	missingDelayTestProxyAt atomic.Int64
	failedDelayTestAt       atomic.Int64
)

func setTestURL(url string) {
	if url == "" {
		return
	}
	constant.DefaultTestURL = url
	testURL.Store(&url)
}

func currentTestURL() string {
	if url := testURL.Load(); url != nil && *url != "" {
		return *url
	}
	return defaultTestURL
}

const (
	delayTimedOut int32 = -1
	delayFailed   int32 = -2
)

func delayValue(delay uint16, timedOut bool) int32 {
	switch {
	case delay > 0:
		return int32(delay)
	case timedOut:
		return delayTimedOut
	default:
		return delayFailed
	}
}

// A name the tunnel does not know is what an apply that fell back to the
// default config looks like: every node of the profile fails its test. Say so
// once a second, not once per node, so the log names the real failure.
func reportMissingDelayTestProxy(name string) {
	now := time.Now().UnixNano()
	last := missingDelayTestProxyAt.Load()
	if last != 0 && now-last < int64(time.Second) {
		return
	}
	if !missingDelayTestProxyAt.CompareAndSwap(last, now) {
		return
	}
	logError("delay test: %q is not part of the applied config", name)
}

func handleDelayTestCall(call *MethodCall) (any, error) {
	params, err := decodeArguments[*TestDelayParams](call)
	if err != nil {
		return nil, err
	}
	ctx, finish := delayTests.start(call.seq)
	defer finish()
	return testDelay(ctx, params)
}

func invalidateDelayTests() {
	delayTests.stop(methodCallSeq.Load())
}

func handleStopDelayCall(call *MethodCall) (any, error) {
	delayTests.stop(call.seq)
	return nil, nil
}

func testDelay(parent context.Context, params *TestDelayParams) (*Delay, error) {
	busy := &MethodError{Code: "probe_busy", Message: "Delay probe queue is busy"}
	stale := &MethodError{Code: "probe_stale", Message: "Delay probe no longer belongs to the current route"}
	if parent.Err() != nil {
		return nil, stale
	}
	url := params.TestUrl
	if url == "" {
		url = currentTestURL()
	}
	result := &Delay{Name: params.ProxyName, Url: url, Value: delayFailed}

	proxy := lookupProxy(params.ProxyName)
	if proxy == nil {
		reportMissingDelayTestProxy(params.ProxyName)
		return nil, &MethodError{Code: "probe_unavailable", Message: "Node is not in the active profile"}
	}

	epoch, version, generation := probePathStamp()
	configuredTimeout, _ := configuredTestTimeout(proxy.Name(), url)
	timeout := effectiveDelayTestTimeout(params.Timeout, configuredTimeout)
	if !delayTestSlots.acquireWithin(parent, min(timeout, delayTestAdmissionTimeout)) {
		if parent.Err() != nil {
			return nil, stale
		}
		return nil, busy
	}
	defer delayTestSlots.release()

	if parent.Err() != nil || lookupProxy(params.ProxyName) != proxy {
		return nil, stale
	}
	ctx, cancel := context.WithTimeout(parent, timeout)
	defer cancel()
	delay, err := measureManualDelay(ctx, proxy, url, adapter.UnifiedDelay.Load())
	afterEpoch, afterVersion, afterGeneration := probePathStamp()
	if parent.Err() != nil || lookupProxy(params.ProxyName) != proxy ||
		afterEpoch != epoch || afterVersion != version || afterGeneration != generation {
		return nil, stale
	}
	if err != nil {
		reportDelayTestFailure(params.ProxyName, err)
		if probeErrorKind(err) == probeErrorTimeout {
			result.Value = delayTimedOut
		}
	} else {
		result.Value = int32(max(1, delay.Milliseconds()))
	}
	return result, nil
}

// A shared failure can turn an entire group red. Keep the underlying dial
// error available for diagnosis without flooding logs during a batch test.
func reportDelayTestFailure(name string, err error) {
	now := time.Now().UnixNano()
	last := failedDelayTestAt.Load()
	if last != 0 && now-last < int64(time.Second) {
		return
	}
	if failedDelayTestAt.CompareAndSwap(last, now) {
		logError("delay test: %q failed: %v", name, err)
	}
}

// A subscription's timeout must not outrun the host's 30s RPC guard.
func effectiveDelayTestTimeout(requestedMillis int64, configured time.Duration) time.Duration {
	requestedMillis = min(requestedMillis, maxDelayTestTimeout.Milliseconds())
	if requestedMillis <= 0 && configured > 0 {
		return min(configured, maxDelayTestTimeout)
	}
	return min(max(timeoutFromMillis(requestedMillis, defaultDelayTestTimeout), configured), maxDelayTestTimeout)
}

type testTimeoutProvider interface {
	TestTimeout(url string) (time.Duration, bool)
}

// The longest stands, so no scheduled check passes a node the manual test fails.
func configuredTestTimeout(name, url string) (time.Duration, bool) {
	var longest time.Duration
	for _, pd := range tunnel.ProvidersSnapshot() {
		timed, ok := pd.(testTimeoutProvider)
		if !ok {
			continue
		}
		timeout, ok := timed.TestTimeout(url)
		if !ok || timeout <= longest {
			continue
		}
		if slices.ContainsFunc(pd.Proxies(), func(p constant.Proxy) bool { return p.Name() == name }) {
			longest = timeout
		}
	}
	return longest, longest > 0
}
