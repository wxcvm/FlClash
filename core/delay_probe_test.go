package core

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

func TestManualDelayValidatesHTTPAndLeavesProviderHistoryAlone(t *testing.T) {
	previous := adapter.UnifiedDelay.Swap(false)
	t.Cleanup(func() { adapter.UnifiedDelay.Store(previous) })
	node := namedProxy("test-delay-node")
	tunnel.UpdateProxies(map[string]constant.Proxy{node.Name(): node}, nil)
	t.Cleanup(func() { tunnel.UpdateProxies(nil, nil) })

	tests := []struct {
		name        string
		path        string
		status      int
		wantSuccess bool
	}{
		{"healthy 204 target", "/generate_204", http.StatusNoContent, true},
		{"interception page", "/generate_204", http.StatusOK, false},
		{"redirect", "/generate_204", http.StatusFound, false},
		{"gateway error", "/generate_204", http.StatusBadGateway, false},
		{"custom success target", "/health", http.StatusOK, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != tt.path {
					t.Errorf("path = %s, want %s without following redirects", r.URL.Path, tt.path)
				}
				if r.Method != http.MethodHead {
					t.Errorf("method = %s, want HEAD", r.Method)
				}
				if tt.status == http.StatusFound {
					w.Header().Set("Location", "/login")
				}
				w.WriteHeader(tt.status)
			}))
			defer server.Close()
			result, err := testDelay(context.Background(), &TestDelayParams{ProxyName: node.Name(), TestUrl: server.URL + tt.path, Timeout: 2000})
			if err != nil {
				t.Fatal(err)
			}
			if result == nil || (tt.wantSuccess && result.Value <= 0) || (!tt.wantSuccess && result.Value != delayFailed) {
				t.Errorf("delay = %+v, want success = %t", result, tt.wantSuccess)
			}
			if !node.AliveForTestUrl(server.URL+tt.path) || len(node.DelayHistory()) != 0 {
				t.Error("manual delay changed the node's automatic health state")
			}
		})
	}
}
