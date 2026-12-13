package core

import (
	"fmt"
	"slices"
	"sync"
	"testing"

	"github.com/metacubex/mihomo/constant"
)

func TestDelayMembership(t *testing.T) {
	var index providerMembership
	p := newCachingProvider("source", "a", "b")
	var wg sync.WaitGroup
	for range 50 {
		wg.Go(func() {
			if !index.contains(p, "b") || index.contains(p, "missing") {
				t.Error("wrong membership")
			}
		})
	}
	wg.Wait()
	if got := p.readCount(); got != 1 {
		t.Fatalf("provider read %d times", got)
	}
	replacement := newCachingProvider("source", "c")
	if index.contains(replacement, "a") || !index.contains(replacement, "c") {
		t.Fatal("reused old provider")
	}
	replacement.setProxies("d")
	if index.contains(replacement, "c") || !index.contains(replacement, "d") {
		t.Fatal("reused old version")
	}
	index.reset()
	if !index.contains(replacement, "d") || replacement.readCount() != 3 {
		t.Fatal("reset did not rebuild")
	}
}

func BenchmarkDelayMembership(b *testing.B) {
	names := make([]string, 5000)
	for i := range names {
		names[i] = fmt.Sprintf("node-%04d", i)
	}
	pd := newCachingProvider("source", names...)
	name := names[len(names)-1]
	b.Run("scan", func(b *testing.B) {
		for b.Loop() {
			if !slices.ContainsFunc(pd.Proxies(), func(p constant.Proxy) bool { return p.Name() == name }) {
				b.Fatal(name)
			}
		}
	})
	b.Run("indexed", func(b *testing.B) {
		var index providerMembership
		index.contains(pd, name)
		for b.Loop() {
			if !index.contains(pd, name) {
				b.Fatal(name)
			}
		}
	})
}
