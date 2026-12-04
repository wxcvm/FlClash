package core

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"testing"
	"time"

	"github.com/metacubex/mihomo/component/auth"
	"github.com/metacubex/mihomo/config"
)

func TestMixedHealthUsesTheClientEntry(t *testing.T) {
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodHead || r.Header.Get("Proxy-Authorization") != "" {
			t.Error("wrong probe method or proxy credentials reached the origin")
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer target.Close()
	localProxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodConnect || "http://"+r.Host != target.URL ||
			r.Header.Get("Proxy-Authorization") != "Basic cHJvYmU6Y3JlZA==" {
			t.Error("probe did not use the configured HTTP proxy and authentication")
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		upstream, err := net.DialTimeout("tcp", r.Host, time.Second)
		if err != nil {
			t.Error(err)
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		defer upstream.Close()
		c, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Error(err)
			return
		}
		defer c.Close()
		_, _ = rw.WriteString("HTTP/1.1 200 Connection Established\r\n\r\n")
		_ = rw.Flush()
		go func() { _, _ = io.Copy(upstream, rw.Reader); _ = upstream.Close() }()
		_, _ = io.Copy(c, upstream)
	}))
	defer localProxy.Close()
	proxy, err := url.Parse(localProxy.URL)
	if err != nil {
		t.Fatal(err)
	}
	proxy.User = url.UserPassword("probe", "cred")
	result := checkMixedHealth(context.Background(), probeRequest{url: target.URL, timeout: time.Second}, proxy)
	if result == nil || result.StatusCode != http.StatusNoContent || result.Error != "" {
		t.Fatalf("unexpected probe response: %+v", result)
	}
}

func TestMixedHealthDetectsFailureAfterLocalConnect(t *testing.T) {
	localProxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodConnect || r.Host != "example.test:443" {
			t.Error("expected a CONNECT for the test host")
		}
		c, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Error(err)
			return
		}
		defer c.Close()
		_, _ = rw.WriteString("HTTP/1.1 200 Connection Established\r\n\r\n")
		_ = rw.Flush()
	}))
	defer localProxy.Close()
	proxy, err := url.Parse(localProxy.URL)
	if err != nil {
		t.Fatal(err)
	}
	result := checkRecoveryHealth(context.Background(), "https://example.test",
		func(ctx context.Context, req probeRequest) *ProbeResult { return checkMixedHealth(ctx, req, proxy) },
		func(context.Context, string) ([]netip.Addr, error) {
			return []netip.Addr{netip.MustParseAddr("192.0.2.1")}, nil
		},
	)
	if result.state != "route-unreachable" {
		t.Fatalf("CONNECT alone was mistaken for a healthy path: %+v", result)
	}
}

func TestMixedHealthAuthFailureIsInconclusive(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusProxyAuthRequired)
	}))
	defer server.Close()
	proxy, err := url.Parse(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	probe := func(ctx context.Context, req probeRequest) *ProbeResult { return checkMixedHealth(ctx, req, proxy) }
	target := "https://example.test"
	if result := probe(context.Background(), probeRequest{url: target, timeout: time.Second}); result == nil || !errors.Is(result.cause, errMixedProbeAuth) {
		t.Fatalf("unexpected result: %+v", result)
	}
	result := checkRecoveryHealth(context.Background(), target, probe, func(context.Context, string) ([]netip.Addr, error) {
		t.Error("proxy authentication is not a DNS failure")
		return nil, nil
	})
	if result.state != "inconclusive" {
		t.Fatalf("authentication rejection became a recovery trigger: %+v", result)
	}
}

func TestMixedHealthTracksRuntimeSettings(t *testing.T) {
	cfg := &config.Config{General: &config.General{MixedPort: 7890}}
	first := mixedHealthProxyFor(cfg)
	if first == nil || first.Host != "127.0.0.1:7890" || !sameMixedHealthProxy(first, mixedHealthProxyFor(cfg)) {
		t.Fatal("did not select a stable loopback endpoint")
	}
	cfg.Users = []auth.AuthUser{{User: "a", Pass: "b"}}
	withAuth := mixedHealthProxyFor(cfg)
	if sameMixedHealthProxy(first, withAuth) || withAuth.User.Username() != "a" {
		t.Fatal("missed authentication update")
	}
	cfg.General.MixedPort = 7895
	if sameMixedHealthProxy(withAuth, mixedHealthProxyFor(cfg)) {
		t.Fatal("missed port update")
	}
	cfg.General.Tun.Enable = true
	if mixedHealthProxyFor(cfg) != nil {
		t.Fatal("TUN requires a separate probe path")
	}
	cfg.General.Tun.Enable = false
	cfg.General.AllowLan = true
	cfg.General.BindAddress = "192.0.2.1"
	if mixedHealthProxyFor(cfg) != nil {
		t.Fatal("incorrectly selected a non-loopback listener")
	}
}
