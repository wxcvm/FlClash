package core

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/url"
	"strings"
	"sync/atomic"
	"time"

	"github.com/metacubex/http"
	"github.com/metacubex/mihomo/component/ca"
	"github.com/metacubex/mihomo/constant"
)

const manualDelayWarmBudget = time.Second

var errManualDelayNoWarmConn = errors.New("delay probe has no reusable connection")

func manualDelayStatusOK(path string, status int) bool {
	switch strings.TrimRight(path, "/") {
	case "/generate_204", "/gen_204", "/generate204":
		return status == http.StatusNoContent
	}
	return status >= http.StatusOK && status < http.StatusMultipleChoices
}

// Measure without Proxy.URLTest: that API writes the health history consumed by automatic groups.
func measureManualDelay(ctx context.Context, proxy constant.Proxy, rawURL string, unified bool) (time.Duration, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodHead, rawURL, nil)
	if err != nil {
		return 0, err
	}
	tlsConfig, err := ca.GetTLSConfig(ca.Option{})
	if err != nil {
		return 0, err
	}
	var warm atomic.Bool
	transport := &http.Transport{
		DialContext: func(ctx context.Context, _ string, address string) (net.Conn, error) {
			if warm.Load() {
				return nil, errManualDelayNoWarmConn
			}
			metadata, err := probeMetadata(address)
			if err != nil {
				return nil, err
			}
			return proxy.DialContext(ctx, metadata)
		},
		TLSClientConfig: tlsConfig,
		MaxIdleConns:    1,
		IdleConnTimeout: manualDelayWarmBudget,
	}
	defer transport.CloseIdleConnections()
	client := http.Client{
		Transport: transport,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	sample := func(req *http.Request) (time.Duration, error) {
		start := time.Now()
		response, err := client.Do(req)
		elapsed := time.Since(start)
		if err != nil {
			var wrapped *url.Error
			if errors.As(err, &wrapped) {
				err = wrapped.Err
			}
			return 0, err
		}
		_ = response.Body.Close()
		if !manualDelayStatusOK(request.URL.Path, response.StatusCode) {
			return 0, fmt.Errorf("delay endpoint returned HTTP %d", response.StatusCode)
		}
		return elapsed, nil
	}

	first, err := sample(request)
	if err != nil || !unified || ctx.Err() != nil {
		return first, err
	}
	warm.Store(true)
	warmCtx, cancel := context.WithTimeout(ctx, manualDelayWarmBudget)
	defer cancel()
	if second, err := sample(request.Clone(warmCtx)); err == nil {
		return second, nil
	}
	return first, nil
}
