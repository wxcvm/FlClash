package core

import (
	"sync"

	cp "github.com/metacubex/mihomo/constant/provider"
)

var delayMembers providerMembership

type providerMembership struct {
	mu      sync.Mutex
	entries map[string]*providerMembers
}

type providerMembers struct {
	provider cp.ProxyProvider
	version  uint32
	once     sync.Once
	names    map[string]struct{}
}

func (m *providerMembership) reset() {
	m.mu.Lock()
	m.entries = nil
	m.mu.Unlock()
}

// A profile reload can reuse both name and version. Build outside the
// registry lock so independent providers never wait on each other's lists.
func (m *providerMembership) contains(pd cp.ProxyProvider, name string) bool {
	key, version := pd.Name(), pd.Version()
	m.mu.Lock()
	entry := m.entries[key]
	if entry == nil || entry.provider != pd || entry.version != version {
		if m.entries == nil {
			m.entries = make(map[string]*providerMembers)
		}
		entry = &providerMembers{provider: pd, version: version}
		m.entries[key] = entry
	}
	m.mu.Unlock()
	entry.once.Do(func() {
		proxies := pd.Proxies()
		entry.names = make(map[string]struct{}, len(proxies))
		for _, p := range proxies {
			entry.names[p.Name()] = struct{}{}
		}
	})
	_, ok := entry.names[name]
	return ok
}
