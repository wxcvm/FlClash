# Mihomo failure recovery experiment

Pinned FlClash Mihomo submodule fea29264f541cba170bb8b7dda84697aa1dbcc3b. The source extension fixes
the existing group failure-health-check path instead of adding another poller.
It preserves configured max-failed-times and timeout window (default 5 and
5000ms), the immediate connection-refused path, provider test URLs, tolerance
and selections. TCP and UDP use separate same-node streaks. Successful
non-handshake TCP, initial write handshake success and UDP setup reset the
corresponding streak; cancellation and unsupported operations are ignored.
A single admitted health check per group with a five-second minimum interval
prevents bursts of duplicate checks. Fallback and LoadBalance UDP failures
now feed the same existing provider check. No traffic replay or direct fallback.

This pin already implements the Windows NCSI exclusions and the final-dial-failure
hook for TCP and UDP. The source extension verifies both and tests host callback
delivery, without changing how the tunnel routes or retries dial attempts.

Desktop build hooks and Android's Go binding task run the same verifier as CI.
The verifier checks LF-normalized SHA-256 digests against the committed
`recovery.lock.json` before applying changes and again on every build.
It rejects unreviewed inputs, unexpected patch output and local edits to
managed sources. Review and update the lock alongside any patch change. Use
Python 3 on PATH. For direct Go builds, run
python tool/mihomo-recovery/apply.py core/Clash.Meta in a clean checkout
then build normally. The Windows artifact is a core executable, not a full
installer. Real traffic, protocol handshakes and failure/recovery under load
still require device testing. Provider health checks can be shared across
groups and use their own scheduling; no instantaneous switch guarantee.

## GeoIP.dat / GEOIP.metadb separation

The pinned Mihomo `constant.Path.MMDB()` incorrectly assigns the MMDB file
name to the global `constant.GeoipName`. If an MMDB lookup occurs before a
protobuf `GEOIP` rule finishes loading, the rule may decode `GEOIP.metadb`
as `GeoIP.dat` and reject the whole profile. The reviewed source extension
removes only this MMDB-side assignment; `Path.GeoIP()` still chooses the
protobuf filename, while `Path.MMDB()` still returns the metadata DB path.

`flclash_geo_path_test.go` reproduces both packaged files being present and
ensures MMDB discovery cannot change the protobuf filename. This is applied
by the common source-extension step for local builds and CI.
No user subscription, GEOIP rules or GeoIP resource files are rewritten.
