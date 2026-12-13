package core

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestDelayBusyAndCancelledAreNotNodeVerdicts(t *testing.T) {
	withProbeProxies(t, "node")
	for range cap(delayTestSlots) {
		delayTestSlots.acquire(context.Background())
		defer delayTestSlots.release()
	}
	params := &TestDelayParams{ProxyName: "node", Timeout: 1}
	got, err := testDelay(context.Background(), params)
	var failure *MethodError
	if got != nil || !errors.As(err, &failure) || failure.Code != "probe_busy" {
		t.Fatalf("saturated probe = %+v, %v", got, err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	got, err = testDelay(ctx, params)
	if got != nil || !errors.As(err, &failure) || failure.Code != "probe_stale" {
		t.Fatalf("cancelled probe = %+v, %v", got, err)
	}
}

func TestDelayInvalidationFencesDispatchedCalls(t *testing.T) {
	for _, change := range []func(){bumpRouteEpoch, func() { changeRoute(routeMoved) }, resetNetworkPath} {
		active, finish := delayTests.start(methodCallSeq.Add(1))
		deferred := methodCallSeq.Add(1)
		change()
		late, release := delayTests.start(deferred)
		fresh, done := delayTests.start(methodCallSeq.Add(1))
		if active.Err() == nil || late.Err() == nil || fresh.Err() != nil {
			t.Errorf("active=%v late=%v fresh=%v", active.Err(), late.Err(), fresh.Err())
		}
		finish()
		release()
		done()
	}
}

func TestEffectiveDelayTestTimeout(t *testing.T) {
	tests := []struct {
		name       string
		requested  int64
		configured time.Duration
		want       time.Duration
	}{
		{"manual exceeds provider", 8000, 3 * time.Second, 8 * time.Second},
		{"provider exceeds manual", 2000, 5 * time.Second, 5 * time.Second},
		{"manual only", 2000, 0, 2 * time.Second},
		{"provider only", 0, 3 * time.Second, 3 * time.Second},
		{"default", 0, 0, defaultDelayTestTimeout},
		{"long provider budget", 8000, time.Minute, maxDelayTestTimeout},
		{"long inherited budget", 0, time.Minute, maxDelayTestTimeout},
		{"oversized host budget", 1 << 62, 0, maxDelayTestTimeout},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := effectiveDelayTestTimeout(tt.requested, tt.configured); got != tt.want {
				t.Fatalf("timeout = %v, want %v", got, tt.want)
			}
		})
	}
}
