package core

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"os"
	"time"

	"github.com/metacubex/mihomo/component/resolver"
)

type NetworkDNSTrace struct {
	State        string `json:"state"`
	Host         string `json:"host,omitempty"`
	Resolver     string `json:"resolver,omitempty"`
	CheckedAt    int64  `json:"checked-at"`
	CoreEpoch    uint64 `json:"core-epoch"`
	RouteVersion uint64 `json:"route-version"`
	ProcessID    int    `json:"process-id"`
}

func handleNetworkDNSTrace() (result NetworkDNSTrace) {
	result.State = "stopped"
	result.ProcessID = os.Getpid()
	defer func() { result.CheckedAt = time.Now().UnixMilli() }()
	if !isRunning.Load() {
		return
	}
	result.CoreEpoch, result.RouteVersion = routeStamp()
	configMu.Lock()
	result.Resolver = "profile-configured"
	if currentConfig != nil && len(currentConfig.DNS.NameServer) == 1 && currentConfig.DNS.NameServer[0].Net == "system" {
		result.Resolver = "system-configured"
	}
	configMu.Unlock()
	var nonce [12]byte
	if _, err := rand.Read(nonce[:]); err != nil {
		result.State = "inconclusive"
		return
	}
	result.Host = "flclash-core-" + hex.EncodeToString(nonce[:]) + ".example.com"
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	addresses, err := resolver.LookupIP(ctx, result.Host)
	switch {
	case ctx.Err() != nil:
		result.State = "timeout"
	case err != nil || len(addresses) == 0:
		result.State = "no-address"
	default:
		result.State = "answered"
	}
	if epoch, version := routeStamp(); epoch != result.CoreEpoch || version != result.RouteVersion || !isRunning.Load() {
		result.State = "stale"
	}
	return
}
