package core

import (
	"context"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	downloadSpeedBytes    = 2 * 1024 * 1024
	sustainedSpeedBytes   = 8 * 1024 * 1024
	sustainedSpeedStreams = 4
	minSpeedSampleBytes   = 256 * 1024
	downloadSpeedWindow   = 12 * time.Second
	downloadSpeedTimeout  = 28 * time.Second
)

type SpeedTestParams struct {
	ProxyName string `json:"proxy-name"`
	Sustained bool   `json:"sustained,omitempty"`
	TestURL   string `json:"test-url,omitempty"`
}

type SpeedTestResult struct {
	Name                   string `json:"name"`
	Bytes                  int64  `json:"bytes"`
	BytesPerSecond         int64  `json:"bytes-per-second"`
	Error                  string `json:"error,omitempty"`
	Stage                  string `json:"stage,omitempty"`
	HTTPStatus             int    `json:"http-status,omitempty"`
	FirstBodyMillis        int64  `json:"first-body-ms,omitempty"`
	SampleMillis           int64  `json:"sample-ms,omitempty"`
	ObservedBytesPerSecond int64  `json:"observed-bytes-per-second,omitempty"`
}

func downloadBytesPerSecond(bytes, millis int64) int64 {
	if bytes <= 0 {
		return 0
	}
	if millis < 1 {
		millis = 1
	}
	return bytes * 1000 / millis
}

// Calls run on separate goroutines. The dispatch sequence prevents a late
// cancel handler from stopping a newer test or an older test from starting
// after the host has cancelled it.
type probeCallRegistry struct {
	mu      sync.Mutex
	stopped uint64
	active  map[uint64]context.CancelFunc
}

func (r *probeCallRegistry) start(seq uint64) (context.Context, func()) {
	ctx, cancel := context.WithCancel(context.Background())
	r.mu.Lock()
	if seq <= r.stopped {
		cancel()
	} else {
		if r.active == nil {
			r.active = make(map[uint64]context.CancelFunc)
		}
		r.active[seq] = cancel
	}
	r.mu.Unlock()
	return ctx, func() {
		cancel()
		r.mu.Lock()
		delete(r.active, seq)
		r.mu.Unlock()
	}
}

func (r *probeCallRegistry) stop(seq uint64) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if seq > r.stopped {
		r.stopped = seq
	}
	for id, cancel := range r.active {
		if id <= r.stopped {
			cancel()
			delete(r.active, id)
		}
	}
}

var speedTests probeCallRegistry

func handleSpeedTestCall(call *MethodCall) (any, error) {
	params, err := decodeArguments[*SpeedTestParams](call)
	if err != nil {
		return nil, err
	}
	ctx, finish := speedTests.start(call.seq)
	defer finish()
	return handleTestSpeed(ctx, params), nil
}

func handleStopSpeedCall(call *MethodCall) (any, error) {
	speedTests.stop(call.seq)
	return nil, nil
}

func handleTestSpeed(ctx context.Context, params *SpeedTestParams) *SpeedTestResult {
	return testSpeed(ctx, params, runProbe)
}

// A passive network reset invalidates samples without advancing the route epoch.
func probePathStamp() (epoch, version, generation uint64) {
	generation = networkPathGeneration.Load()
	epoch, version = routeStamp()
	return epoch, version, generation
}

func testSpeed(ctx context.Context, params *SpeedTestParams, run func(context.Context, probeRequest) *ProbeResult) *SpeedTestResult {
	result := &SpeedTestResult{Name: params.ProxyName}
	if ctx.Err() != nil {
		result.Error = "cancelled"
		return result
	}
	if params.ProxyName == "" {
		result.Error = "unavailable"
		return result
	}

	endpoint := strings.TrimSpace(params.TestURL)
	if endpoint != "" {
		parsed, err := url.Parse(endpoint)
		if err != nil || parsed.Scheme != "https" || parsed.Hostname() == "" ||
			parsed.User != nil || parsed.Fragment != "" {
			result.Error = "invalid-endpoint"
			return result
		}
	}
	epoch, version, generation := probePathStamp()
	budget, cancel := context.WithTimeout(ctx, downloadSpeedTimeout)
	defer cancel()
	var measured *SpeedTestResult
	if params.Sustained && endpoint == "" {
		measured = measureSustainedSpeed(budget, params.ProxyName, run)
	} else {
		sampleBytes := int64(downloadSpeedBytes)
		if params.Sustained {
			sampleBytes = sustainedSpeedBytes
		}
		measured = measureSpeedSample(budget, params.ProxyName, endpoint, sampleBytes, run).result
	}
	if ctx.Err() != nil {
		result.Error = "cancelled"
		return result
	}
	afterEpoch, afterVersion, afterGeneration := probePathStamp()
	if afterEpoch != epoch || afterVersion != version || afterGeneration != generation {
		result.Error = "stale"
		return result
	}
	return measured
}

type timedSpeedSample struct {
	result *SpeedTestResult
	start  time.Time
	end    time.Time
}

func measureSustainedSpeed(ctx context.Context, name string, run func(context.Context, probeRequest) *ProbeResult) *SpeedTestResult {
	var samples [sustainedSpeedStreams]timedSpeedSample
	var workers sync.WaitGroup
	for i := range samples {
		workers.Go(func() {
			samples[i] = measureSpeedSample(ctx, name, "", sustainedSpeedBytes/sustainedSpeedStreams, run)
		})
	}
	workers.Wait()

	var first, failure, timed *SpeedTestResult
	var start, end time.Time
	var measuredBytes int64
	var count int
	for _, sample := range samples {
		result := sample.result
		if result.BytesPerSecond <= 0 {
			if failure == nil || result.ObservedBytesPerSecond > failure.ObservedBytesPerSecond {
				failure = result
			}
			continue
		}
		if first == nil {
			first = result
		}
		if sample.start.IsZero() || !sample.end.After(sample.start) {
			continue
		}
		if timed == nil || sample.start.Before(start) {
			timed = result
			start = sample.start
		}
		if sample.end.After(end) {
			end = sample.end
		}
		measuredBytes += result.Bytes
		count++
	}
	if count < 2 {
		if timed != nil {
			return timed
		}
		if first != nil {
			return first
		}
		return failure
	}
	// The streams overlap: divide bytes by their shared wall-clock span.
	total := *timed
	total.Bytes = measuredBytes
	total.SampleMillis = max(1, end.Sub(start).Milliseconds())
	total.BytesPerSecond = downloadBytesPerSecond(total.Bytes, total.SampleMillis)
	return &total
}

func measureSpeedSample(ctx context.Context, name, endpoint string, sampleBytes int64, run func(context.Context, probeRequest) *ProbeResult) timedSpeedSample {
	result := &SpeedTestResult{Name: name}
	sample := timedSpeedSample{result: result}
	if endpoint == "" {
		endpoint = "https://speed.cloudflare.com/__down?bytes=" + strconv.FormatInt(sampleBytes, 10)
	}
	probe := run(ctx, probeRequest{
		method:         http.MethodGet,
		url:            endpoint,
		proxyName:      name,
		timeout:        downloadSpeedTimeout,
		downloadWindow: downloadSpeedWindow,
		downloadBytes:  sampleBytes,
		noRedirect:     true,
		headers: map[string]string{
			"Accept-Encoding": "identity",
			"Cache-Control":   "no-cache",
		},
	})
	if probe == nil {
		result.Error = "busy"
		if ctx.Err() != nil {
			result.Error = probeErrorTimeout
		}
		return sample
	}
	sample.start = probe.downloadStarted
	sample.end = probe.downloadFinished
	result.HTTPStatus = probe.StatusCode
	result.Stage = probe.Stage
	result.FirstBodyMillis = probe.FirstBodyMillis
	if probe.StatusCode != http.StatusOK {
		result.Error = probe.Error
		switch {
		case probe.StatusCode != 0:
			result.Error = "http"
		case result.Error == "":
			result.Error = probeErrorFailed
		}
		return sample
	}
	// A slow node can transfer real data without finishing 2 MiB in 12s.
	// Keep a sufficiently large deadline-limited sample, but never count
	// a canceled request, premature EOF, or an HTTP error as throughput.
	complete := probe.Error == "" && probe.DownloadBytes == sampleBytes
	partial := probe.Error == probeErrorTimeout &&
		probe.DownloadBytes >= minSpeedSampleBytes &&
		probe.DownloadBytes < sampleBytes &&
		probe.DownloadMillis > 0
	if !complete && !partial {
		result.Error = probe.Error
		if result.Error == probeErrorTimeout && probe.DownloadBytes > 0 && probe.DownloadMillis > 0 {
			result.Error = "insufficient-sample"
			result.Bytes = probe.DownloadBytes
			result.SampleMillis = probe.DownloadMillis
			result.ObservedBytesPerSecond = downloadBytesPerSecond(result.Bytes, result.SampleMillis)
		} else if result.Error == "" {
			result.Error = "insufficient-sample"
		}
		return sample
	}

	result.Stage = ""
	result.Bytes = probe.DownloadBytes
	result.SampleMillis = probe.DownloadMillis
	result.BytesPerSecond = downloadBytesPerSecond(result.Bytes, probe.DownloadMillis)
	return sample
}
