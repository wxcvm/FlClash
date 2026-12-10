package core

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

func TestUnifiedDelayPreservesFirstSuccessfulMeasurement(t *testing.T) {
	previous := adapter.UnifiedDelay.Load()
	adapter.UnifiedDelay.Store(true)
	t.Cleanup(func() { adapter.UnifiedDelay.Store(previous) })
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if calls.Add(1) == 1 {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		<-req.Context().Done()
	}))
	t.Cleanup(server.Close)
	tunnel.UpdateProxies(map[string]constant.Proxy{"node": namedProxy("node")}, nil)
	t.Cleanup(func() { tunnel.UpdateProxies(nil, nil) })

	started := time.Now()
	result, err := testDelay(context.Background(), &TestDelayParams{
		ProxyName: "node", TestUrl: server.URL, Timeout: 5000,
	})
	if err != nil {
		t.Fatal(err)
	}
	if elapsed := time.Since(started); elapsed > manualDelayWarmBudget+2*time.Second {
		t.Errorf("warm request stretched a successful sample to %v", elapsed)
	}
	if calls.Load() != 2 {
		t.Fatalf("expected both HEAD attempts, got %d", calls.Load())
	}
	if result == nil || result.Value <= 0 || result.Value >= 1500 {
		t.Fatalf("expected first successful latency, got %+v", result)
	}
}

func TestUnifiedManualDelayRejectsAnInvalidWarmResponse(t *testing.T) {
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if calls.Add(1) == 1 {
			time.Sleep(30 * time.Millisecond)
			w.WriteHeader(http.StatusNoContent)
			return
		}
		w.WriteHeader(http.StatusBadGateway)
	}))
	defer server.Close()
	elapsed, err := measureManualDelay(t.Context(), namedProxy("node"), server.URL+"/generate_204", true)
	if err != nil || elapsed < 30*time.Millisecond || calls.Load() != 2 {
		t.Fatalf("cold sample lost after invalid warm reply: elapsed = %v, calls = %d, error = %v", elapsed, calls.Load(), err)
	}
}

func TestUnifiedManualDelayDoesNotRedialAClosedConnection(t *testing.T) {
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		calls.Add(1)
		w.Header().Set("Connection", "close")
		w.WriteHeader(http.StatusNoContent)
	}))
	defer server.Close()
	if _, err := measureManualDelay(t.Context(), namedProxy("node"), server.URL, true); err != nil || calls.Load() != 1 {
		t.Fatalf("want only the successful cold request: calls = %d, error = %v", calls.Load(), err)
	}
}
