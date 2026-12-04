package core

import (
	"context"
	"net/netip"
	"net/url"
	"testing"
)

func TestRecoveryTargetsAreIndependent(t *testing.T) {
	for _, target := range []string{
		"https://www.gstatic.com/generate_204", "https://CLOUDFLARE.COM./private?token=secret",
		"https://a.cloudflare.com/", "https://example.test/", "https://192.0.2.1/",
	} {
		targets := recoveryTargets(target)
		if len(targets) != 2 || targets[0] != target {
			t.Fatalf("unexpected targets: %v", targets)
		}
		a, _ := url.Parse(targets[0])
		b, _ := url.Parse(targets[1])
		if a.Hostname() == b.Hostname() {
			t.Fatal("reused primary host")
		}
	}
	if got := recoveryTargets("not a URL"); got != nil {
		t.Fatalf("accepted invalid target: %v", got)
	}
}

func TestRecoveryConsensusPreservesPartialConnectivity(t *testing.T) {
	for _, tc := range []struct{ first, second, want string }{
		{"reachable", "reachable", "reachable"},
		{"dns-failure", "reachable", "partial-connectivity"},
		{"route-unreachable", "http-response", "partial-connectivity"},
		{"reachable", "inconclusive", "partial-connectivity"},
		{"http-response", "http-response", "http-response"},
		{"tls-failure", "tls-failure", "tls-failure"},
		{"reachable", "tls-failure", "partial-connectivity"},
		{"dns-failure", "dns-failure", "dns-failure"},
		{"dns-failure", "route-unreachable", "route-unreachable"},
		{"route-unreachable", "inconclusive", "inconclusive"},
		{"inconclusive", "inconclusive", "inconclusive"},
	} {
		t.Run(tc.first+"/"+tc.second, func(t *testing.T) {
			result := combineRecoveryChecks([]RecoveryHealthCheck{{State: tc.first}, {State: tc.second}})
			if result.state != tc.want {
				t.Fatalf("got %+v, want %s", result, tc.want)
			}
		})
	}
}

func TestRecoveryConsensusDoesNotExposePrivateURL(t *testing.T) {
	result := checkRecoveryConsensus(context.Background(), "https://example.test/private?token=secret",
		func(context.Context, probeRequest) *ProbeResult { return &ProbeResult{StatusCode: 204} },
		func(context.Context, string) ([]netip.Addr, error) { t.Error("unexpected DNS lookup"); return nil, nil },
	)
	if result.state != "reachable" || len(result.checks) != 2 || result.checks[0].Host != "example.test" {
		t.Fatalf("unexpected checks: %+v", result)
	}
}

func TestRecoveryConsensusCancellationDoesNotAuthorizeRecovery(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	result := checkRecoveryConsensus(ctx, "https://example.test/",
		func(ctx context.Context, _ probeRequest) *ProbeResult { <-ctx.Done(); return nil }, nil)
	if result.state != "inconclusive" {
		t.Fatalf("cancellation became failure: %+v", result)
	}
}
