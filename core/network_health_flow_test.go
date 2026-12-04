package core

import (
	"testing"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

type recoveryTestTracker struct {
	statistic.Tracker
	id   string
	info *statistic.TrackerInfo
}

func (r *recoveryTestTracker) ID() string                   { return r.id }
func (r *recoveryTestTracker) Info() *statistic.TrackerInfo { return r.info }

func TestRecoveryTrafficCountsOnlyAProgressingExistingProxyStream(t *testing.T) {
	makeTracker := func(id string, kind constant.Type, network constant.NetWork, outbound string) *recoveryTestTracker {
		return &recoveryTestTracker{id: id, info: &statistic.TrackerInfo{
			Metadata: &constant.Metadata{Type: kind, NetWork: network},
			Chain:    constant.Chain{outbound},
		}}
	}
	old := makeTracker("existing", constant.HTTPS, constant.TCP, "proxy")
	internal := makeTracker("core-probe", constant.INNER, constant.TCP, "proxy")
	direct := makeTracker("local", constant.TUN, constant.TCP, "DIRECT")
	datagram := makeTracker("dns", constant.TUN, constant.UDP, "proxy")
	old.info.DownloadTotal.Add(100)
	current := map[string]statistic.Tracker{
		old.id: old, internal.id: internal, direct.id: direct, datagram.id: datagram,
	}
	existing := snapshotRecoveryDownloads(func(yield func(statistic.Tracker) bool) {
		for _, tracker := range current {
			if !yield(tracker) {
				break
			}
		}
	}, func(name string) bool { return name == "proxy" })
	if len(existing) != 1 || existing[old.id] != 100 {
		t.Fatalf("unexpected tracked downloads: %v", existing)
	}

	fresh := makeTracker("new-probe", constant.HTTPS, constant.TCP, "proxy")
	fresh.info.DownloadTotal.Add(1024)
	current[fresh.id] = fresh
	internal.info.DownloadTotal.Add(512)
	old.info.UploadTotal.Add(200)

	find := func(id string) statistic.Tracker { return current[id] }
	if progressingRecoveryDownload(existing, find) {
		t.Fatal("new traffic, internal traffic, or upload alone counted as an existing download")
	}
	old.info.DownloadTotal.Add(1)
	if !progressingRecoveryDownload(existing, find) {
		t.Fatal("a progressing existing stream did not veto recovery")
	}
	delete(current, old.id)
	if progressingRecoveryDownload(existing, find) {
		t.Fatal("a closed stream counted as active")
	}
}
