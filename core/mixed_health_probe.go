package core

import (
	"bufio"
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"net"
	"net/url"
	"runtime"
	"strconv"
	"time"

	"github.com/metacubex/http"
	"github.com/metacubex/mihomo/component/ca"
	"github.com/metacubex/mihomo/config"
)

var errMixedProbeAuth = errors.New("mixed probe proxy authentication rejected")

func mixedHealthProxyFor(cfg *config.Config) *url.URL {
	if cfg == nil || cfg.General == nil || cfg.General.Tun.Enable ||
		!loopbackMixedPort(cfg.General.MixedPort, cfg.General.AllowLan, cfg.General.BindAddress) {
		return nil
	}
	proxy := &url.URL{
		Scheme: "http",
		Host:   net.JoinHostPort("127.0.0.1", strconv.Itoa(cfg.General.MixedPort)),
	}
	if len(cfg.Users) > 0 {
		user := cfg.Users[len(cfg.Users)-1]
		proxy.User = url.UserPassword(user.User, user.Pass)
	}
	return proxy
}

func activeMixedHealthProxy() *url.URL {
	if runtime.GOOS != "windows" {
		return nil
	}
	configMu.Lock()
	defer configMu.Unlock()
	return mixedHealthProxyFor(currentConfig)
}

func sameMixedHealthProxy(a, b *url.URL) bool {
	if a == nil || b == nil {
		return a == b
	}
	return a.Host == b.Host && a.User.String() == b.User.String()
}

type mixedProbeConn struct {
	net.Conn
	reader *bufio.Reader
}

func (c mixedProbeConn) Read(b []byte) (int, error) { return c.reader.Read(b) }

// Use CONNECT for HTTP too: a proxy-generated 502 is not an origin response.
func dialMixedProbe(ctx context.Context, proxy *url.URL, address string) (net.Conn, error) {
	dialer := &net.Dialer{}
	conn, err := dialer.DialContext(ctx, "tcp4", proxy.Host)
	if err != nil {
		return nil, err
	}
	stop := context.AfterFunc(ctx, func() { _ = conn.Close() })
	defer stop()
	if deadline, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(deadline)
	}
	request := &http.Request{
		Method: http.MethodConnect,
		URL:    &url.URL{Host: address},
		Host:   address,
		Header: make(http.Header),
	}
	if proxy.User != nil {
		pass, _ := proxy.User.Password()
		token := base64.StdEncoding.EncodeToString([]byte(proxy.User.Username() + ":" + pass))
		request.Header.Set("Proxy-Authorization", "Basic "+token)
	}
	if err = request.Write(conn); err != nil {
		_ = conn.Close()
		return nil, err
	}
	reader := bufio.NewReader(conn)
	response, err := http.ReadResponse(reader, request)
	if err != nil {
		_ = conn.Close()
		return nil, err
	}
	if response.StatusCode != http.StatusOK {
		_ = conn.Close()
		if response.StatusCode == http.StatusProxyAuthRequired {
			return nil, errMixedProbeAuth
		}
		return nil, fmt.Errorf("mixed probe CONNECT returned HTTP %d", response.StatusCode)
	}
	return mixedProbeConn{Conn: conn, reader: reader}, nil
}

func checkMixedHealth(ctx context.Context, probe probeRequest, proxy *url.URL) *ProbeResult {
	if !probeSlots.acquireWithin(ctx, probe.timeout) {
		return nil
	}
	defer probeSlots.release()
	ctx, cancel := context.WithTimeout(ctx, probe.timeout)
	defer cancel()
	fail := func(err error) *ProbeResult {
		return &ProbeResult{Error: probeErrorKind(err), cause: err}
	}
	tlsConfig, err := ca.GetTLSConfig(ca.Option{})
	if err != nil {
		return fail(err)
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodHead, probe.url, nil)
	if err != nil {
		return fail(err)
	}
	transport := &http.Transport{
		DialContext: func(_ context.Context, _, address string) (net.Conn, error) {
			return dialMixedProbe(ctx, proxy, address)
		},
		TLSClientConfig:   tlsConfig,
		DisableKeepAlives: true,
	}
	defer transport.CloseIdleConnections()
	client := &http.Client{
		Transport:     transport,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	begin := time.Now()
	response, err := client.Do(request)
	if err != nil {
		return fail(err)
	}
	_ = response.Body.Close()
	return &ProbeResult{StatusCode: response.StatusCode, Delay: time.Since(begin).Milliseconds()}
}
