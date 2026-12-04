package core

import (
	"io"
	"net"
	"strconv"
	"testing"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

type pipeTracker interface {
	statistic.Tracker
	io.Writer
}

func newPipeTracker(t *testing.T) pipeTracker {
	t.Helper()
	local, remote := net.Pipe()
	go func() { _, _ = io.Copy(io.Discard, remote) }()
	direct := outbound.NewDirectWithOption(outbound.DirectOption{Name: "DIRECT"})
	tracker := statistic.NewTCPTracker(
		outbound.NewConn(local, direct),
		statistic.DefaultManager,
		&constant.Metadata{},
		nil,
		0,
		0,
		false,
	)
	t.Cleanup(func() {
		_ = tracker.Close()
		_ = remote.Close()
	})
	return tracker
}

func collectDelivered(watch *requestTrafficWatch, isOpen func(string) bool) (changed []RequestTraffic, watching bool) {
	watching = watch.collect(isOpen, func(traffic []RequestTraffic) bool {
		changed = traffic
		return true
	})
	return changed, watching
}

func TestRequestTrafficReportsChangesUntilTheRequestCloses(t *testing.T) {
	tracker := newPipeTracker(t)
	watch := requestTrafficWatch{requests: map[string]*watchedRequest{}}
	open := true
	isOpen := func(string) bool { return open }

	if !watch.add(tracker) {
		t.Fatal("the first request did not start the watch")
	}
	if changed, watching := collectDelivered(&watch, isOpen); len(changed) != 0 || !watching {
		t.Fatalf("idle request: changed %v, watching %v", changed, watching)
	}

	if _, err := tracker.Write([]byte("hello")); err != nil {
		t.Fatalf("write: %v", err)
	}
	changed, _ := collectDelivered(&watch, isOpen)
	if len(changed) != 1 || changed[0].Id != tracker.ID() || changed[0].Upload != 5 || changed[0].Closed {
		t.Fatalf("after a write: %v", changed)
	}
	if changed, _ := collectDelivered(&watch, isOpen); len(changed) != 0 {
		t.Fatalf("unchanged traffic reported again: %v", changed)
	}

	if _, err := tracker.Write([]byte("bye")); err != nil {
		t.Fatalf("write: %v", err)
	}
	open = false
	changed, watching := collectDelivered(&watch, isOpen)
	if len(changed) != 1 || changed[0].Upload != 8 || !changed[0].Closed || watching {
		t.Fatalf("closed request: changed %v, watching %v", changed, watching)
	}
	if !watch.add(tracker) {
		t.Fatal("a request after the watch stopped did not restart it")
	}
}

func TestRequestTrafficReportsTheCloseOfAnIdleRequest(t *testing.T) {
	tracker := newPipeTracker(t)
	watch := requestTrafficWatch{requests: map[string]*watchedRequest{}}
	open := true
	isOpen := func(string) bool { return open }

	watch.add(tracker)
	if _, err := tracker.Write([]byte("hello")); err != nil {
		t.Fatalf("write: %v", err)
	}
	collectDelivered(&watch, isOpen)
	open = false
	changed, watching := collectDelivered(&watch, isOpen)
	want := RequestTraffic{Id: tracker.ID(), Upload: 5, Closed: true}
	if len(changed) != 1 || changed[0] != want || watching {
		t.Fatalf("closed idle request: changed %v, watching %v", changed, watching)
	}
}

func TestRequestTrafficKeepsARequestTheManagerHasNotStoredYet(t *testing.T) {
	tracker := newPipeTracker(t)
	watch := requestTrafficWatch{requests: map[string]*watchedRequest{}}
	closed := func(string) bool { return false }

	watch.add(tracker)
	if _, watching := collectDelivered(&watch, closed); !watching {
		t.Fatal("a request announced before it was stored was dropped on its first report")
	}
	changed, watching := collectDelivered(&watch, closed)
	if watching || len(changed) != 1 || !changed[0].Closed {
		t.Fatalf("closed request was not reported: changed %v, watching %v", changed, watching)
	}
}

func TestRequestTrafficResendsTheLastTotalsOfAClosedRequestUntilQueued(t *testing.T) {
	tracker := newPipeTracker(t)
	watch := requestTrafficWatch{requests: map[string]*watchedRequest{}}
	open := true
	isOpen := func(string) bool { return open }
	dropped := func([]RequestTraffic) bool { return false }

	watch.add(tracker)
	collectDelivered(&watch, isOpen)
	if _, err := tracker.Write([]byte("bye")); err != nil {
		t.Fatalf("write: %v", err)
	}
	open = false
	if !watch.collect(isOpen, dropped) {
		t.Fatal("a closed request whose last totals were dropped was let go")
	}
	changed, watching := collectDelivered(&watch, isOpen)
	if len(changed) != 1 || changed[0].Upload != 3 || !changed[0].Closed || watching {
		t.Fatalf("after the dropped report: changed %v, watching %v", changed, watching)
	}
}

func TestRequestTrafficGivesUpOnAClosedRequestItCannotReport(t *testing.T) {
	tracker := newPipeTracker(t)
	watch := requestTrafficWatch{requests: map[string]*watchedRequest{}}
	closed := func(string) bool { return false }
	dropped := func([]RequestTraffic) bool { return false }

	watch.add(tracker)
	watch.collect(closed, dropped)
	if _, err := tracker.Write([]byte("bye")); err != nil {
		t.Fatalf("write: %v", err)
	}
	for report := 1; report <= requestTrafficCloseRetries; report++ {
		if !watch.collect(closed, dropped) {
			t.Fatalf("let go after %d dropped reports", report)
		}
	}
	if watch.collect(closed, dropped) {
		t.Fatal("a closed request outlived its retries")
	}
}

func TestRequestTrafficReleasesIdleMapAndRestarts(t *testing.T) {
	tracker := newPipeTracker(t)
	var watch requestTrafficWatch
	if !watch.add(tracker) || watch.peak != 1 {
		t.Fatal("initial watch did not allocate")
	}
	closed := func(string) bool { return false }
	collectDelivered(&watch, closed)
	collectDelivered(&watch, closed)
	if watch.requests != nil || watch.peak != 0 || watch.running {
		t.Fatal("idle watch retained its backing map")
	}
	if !watch.add(tracker) || watch.peak != 1 {
		t.Fatal("watch did not restart after releasing the map")
	}
	watch.clear()
	if watch.requests != nil || watch.peak != 0 || watch.running {
		t.Fatal("clear retained its backing map")
	}
}

func TestRequestTrafficCompactsAfterLargeBurst(t *testing.T) {
	remaining := &watchedRequest{upload: 42, closedReports: 2}
	watch := requestTrafficWatch{
		requests: map[string]*watchedRequest{"keep": remaining},
		peak:     requestTrafficCompactThreshold,
		running:  true,
	}
	for i := 0; i < requestTrafficCompactThreshold/4; i++ {
		watch.requests[strconv.Itoa(i)] = &watchedRequest{}
	}
	watch.compactLocked()
	if watch.peak != requestTrafficCompactThreshold {
		t.Fatal("compacted before the low water mark")
	}
	delete(watch.requests, "0")
	watch.compactLocked()
	if watch.peak != requestTrafficCompactThreshold/4 ||
		len(watch.requests) != requestTrafficCompactThreshold/4 ||
		watch.requests["keep"] != remaining {
		t.Fatal("compaction did not preserve remaining requests")
	}
}
