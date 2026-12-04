package core

import (
	"sync"
	"time"

	"github.com/metacubex/mihomo/tunnel/statistic"
)

// mihomo announces a connection only as it opens, and has no hook for its
// close; the request list learns the traffic that follows, and the close, from
// these reports.
const requestTrafficInterval = time.Second

// A full bulk queue drops a report; a closed request holds its connection only this many retries.
const requestTrafficCloseRetries = 5

// Only compact large, substantially drained maps; ordinary traffic must not
// repeatedly allocate a new map for small fluctuations.
const requestTrafficCompactThreshold = 1024

type RequestTraffic struct {
	Id       string `json:"id"`
	Upload   int64  `json:"upload"`
	Download int64  `json:"download"`
	Closed   bool   `json:"closed,omitempty"`
}

type watchedRequest struct {
	tracker  statistic.Tracker
	upload   int64
	download int64
	// The tracker is announced before the manager stores it, so a request
	// missing from the manager on its first report may still be opening.
	fresh         bool
	closedReports int
}

type requestTrafficWatch struct {
	mu       sync.Mutex
	requests map[string]*watchedRequest
	peak     int
	running  bool
}

var currentRequestTraffic requestTrafficWatch

func (w *requestTrafficWatch) add(tracker statistic.Tracker) (start bool) {
	info := tracker.Info()
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.requests == nil {
		w.requests = make(map[string]*watchedRequest)
	}
	w.requests[tracker.ID()] = &watchedRequest{
		tracker:  tracker,
		upload:   info.UploadTotal.Load(),
		download: info.DownloadTotal.Load(),
		fresh:    true,
	}
	w.peak = max(w.peak, len(w.requests))
	start = !w.running
	w.running = true
	return start
}

func (w *requestTrafficWatch) collect(
	isOpen func(id string) bool,
	queue func([]RequestTraffic) (queued bool),
) (watching bool) {
	w.mu.Lock()
	defer w.mu.Unlock()
	var changed []RequestTraffic
	for id, request := range w.requests {
		if request.closedReports > 0 || !request.fresh && !isOpen(id) {
			request.closedReports++
		}
		request.fresh = false
		info := request.tracker.Info()
		upload, download := info.UploadTotal.Load(), info.DownloadTotal.Load()
		closed := request.closedReports > 0
		if closed || upload != request.upload || download != request.download {
			changed = append(changed, RequestTraffic{Id: id, Upload: upload, Download: download, Closed: closed})
		}
	}
	queued := len(changed) == 0 || queue(changed)
	if queued {
		for _, traffic := range changed {
			request := w.requests[traffic.Id]
			request.upload, request.download = traffic.Upload, traffic.Download
		}
	}
	for id, request := range w.requests {
		if request.closedReports > 0 && (queued || request.closedReports > requestTrafficCloseRetries) {
			delete(w.requests, id)
		}
	}
	w.compactLocked()
	w.running = len(w.requests) > 0
	return w.running
}

// The Go map does not necessarily return its backing storage when entries
// are deleted. Release the idle map, or rebuild a large map after a burst
// subsides, without dropping any of the remaining live or retrying requests.
func (w *requestTrafficWatch) compactLocked() {
	remaining := len(w.requests)
	if remaining == 0 {
		w.requests = nil
		w.peak = 0
		return
	}
	if w.peak < requestTrafficCompactThreshold || remaining > w.peak/4 {
		return
	}
	compact := make(map[string]*watchedRequest, remaining)
	for id, request := range w.requests {
		compact[id] = request
	}
	w.requests = compact
	w.peak = remaining
}

func (w *requestTrafficWatch) clear() {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.requests = nil
	w.peak = 0
	w.running = false
}

func watchRequestTraffic(tracker statistic.Tracker) {
	if currentRequestTraffic.add(tracker) {
		go runRequestTrafficWatch()
	}
}

func runRequestTrafficWatch() {
	ticker := time.NewTicker(requestTrafficInterval)
	defer ticker.Stop()
	for range ticker.C {
		if !hasEventListener() {
			currentRequestTraffic.clear()
			return
		}
		watching := currentRequestTraffic.collect(
			func(id string) bool {
				return statistic.DefaultManager.Get(id) != nil
			},
			func(changed []RequestTraffic) bool {
				return sendMessage(RequestTrafficMessage, changed)
			},
		)
		if !watching {
			return
		}
	}
}
