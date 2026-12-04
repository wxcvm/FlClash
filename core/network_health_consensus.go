package core

import (
	"context"
	"net/netip"
	"net/url"
	"strings"
	"time"
)

type RecoveryHealthCheck struct {
	Host       string `json:"host"`
	State      string `json:"state"`
	DNS        string `json:"dns"`
	HTTPStatus int    `json:"http-status,omitempty"`
	Delay      int64  `json:"delay,omitempty"`
}

func recoveryTargets(primary string) []string {
	u, err := url.Parse(primary)
	if err != nil || u.Hostname() == "" || (u.Scheme != "https" && u.Scheme != "http") {
		return nil
	}
	host := strings.TrimSuffix(strings.ToLower(u.Hostname()), ".")
	secondary := "https://www.cloudflare.com/cdn-cgi/trace"
	if host == "cloudflare.com" || strings.HasSuffix(host, ".cloudflare.com") {
		secondary = "https://www.gstatic.com/generate_204"
	}
	return []string{primary, secondary}
}

func recoveryResponded(state string) bool {
	return state == "reachable" || state == "http-response"
}

func combineRecoveryChecks(checks []RecoveryHealthCheck) recoveryHealthResult {
	result := recoveryHealthResult{state: "inconclusive", reason: "probe-inconclusive", checks: checks}
	if len(checks) != 2 {
		return result
	}
	responded, healthy, failures, dnsFailures, certificateFailures := 0, 0, 0, 0, 0
	for _, check := range checks {
		if recoveryResponded(check.State) {
			responded++
			if result.status == 0 || check.State == "reachable" {
				result.status, result.delay = check.HTTPStatus, check.Delay
			}
		}
		if check.State == "reachable" {
			healthy++
		}
		if check.State == "dns-failure" || check.State == "route-unreachable" {
			failures++
		}
		if check.State == "dns-failure" {
			dnsFailures++
		}
		if check.State == "tls-failure" {
			certificateFailures++
		}
	}
	switch {
	case healthy == 2:
		result.state, result.reason = "reachable", "reachable"
	case (healthy > 0 && healthy < 2) || (responded > 0 && responded < 2):
		result.state, result.reason = "partial-connectivity", "single-site-failure"
	case responded == 2:
		result.state, result.reason = "http-response", "endpoint-response"
	case dnsFailures == 2:
		result.state, result.reason = "dns-failure", "multi-target-dns-failure"
	case failures == 2:
		result.state, result.reason = "route-unreachable", "multi-target-route-failure"
	case certificateFailures == 2:
		result.state, result.reason = "tls-failure", "certificate-verification"
	}
	return result
}

func checkRecoveryConsensus(ctx context.Context, primary string,
	probe func(context.Context, probeRequest) *ProbeResult,
	lookup func(context.Context, string) ([]netip.Addr, error),
) recoveryHealthResult {
	targets := recoveryTargets(primary)
	if len(targets) != 2 {
		return recoveryHealthResult{state: "invalid-test-url", reason: "invalid-test-url"}
	}
	ctx, cancel := context.WithTimeout(ctx, recoveryProbeTimeout+recoveryDNSDeadline+time.Second)
	defer cancel()
	type completed struct {
		index int
		check RecoveryHealthCheck
	}
	results := make(chan completed, 2)
	checks := make([]RecoveryHealthCheck, 2)
	for i, target := range targets {
		u, _ := url.Parse(target)
		checks[i] = RecoveryHealthCheck{Host: u.Hostname(), State: "inconclusive", DNS: "untested"}
		index, target, host := i, target, u.Hostname()
		safeGo("recoveryEndpoint", func() {
			result := checkRecoveryHealth(ctx, target, probe, lookup)
			results <- completed{index, RecoveryHealthCheck{
				Host: host, State: result.state, DNS: recoveryDNSState(result, host),
				HTTPStatus: result.status, Delay: result.delay,
			}}
		})
	}
	for range targets {
		select {
		case result := <-results:
			checks[result.index] = result.check
		case <-ctx.Done():
			return combineRecoveryChecks(checks)
		}
	}
	return combineRecoveryChecks(checks)
}
