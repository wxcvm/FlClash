package core

import (
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

const recoveryTrafficSampleLimit = 256

func snapshotRecoveryDownloads(
	list func(func(statistic.Tracker) bool),
	isProxied func(string) bool,
) map[string]int64 {
	var existing map[string]int64
	list(func(t statistic.Tracker) bool {
		info := t.Info()
		if info == nil || info.Metadata == nil || info.Metadata.Type == constant.INNER ||
			info.Metadata.NetWork != constant.TCP || len(info.Chain) == 0 ||
			!isProxied(info.Chain.Last()) {
			return true
		}
		if existing == nil {
			existing = make(map[string]int64)
		}
		existing[t.ID()] = info.DownloadTotal.Load()
		return len(existing) < recoveryTrafficSampleLimit
	})
	return existing
}

func progressingRecoveryDownload(existing map[string]int64, find func(string) statistic.Tracker) bool {
	for id, before := range existing {
		if t := find(id); t != nil && t.Info().DownloadTotal.Load() > before {
			return true
		}
	}
	return false
}
