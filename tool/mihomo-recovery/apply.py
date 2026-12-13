#!/usr/bin/env python3
"""Apply reviewed changes to FlClash's pinned Mihomo submodule."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
here = Path(__file__).resolve().parent
if subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip() != "fea29264f541cba170bb8b7dda84697aa1dbcc3b":
    raise SystemExit("Unreviewed Mihomo revision")

def digest(path):
    return hashlib.sha256(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest()

lock = json.loads((here / "recovery.lock.json").read_text(encoding="utf-8"))
changes = json.loads((here / "changes.json").read_text(encoding="utf-8"))
inputs = [p for p in sorted(here.iterdir()) if p.name != "recovery.lock.json" and p.suffix in (".json", ".go", ".py")]
managed = [
    "adapter/adapter.go", "constant/path.go", "constant/flclash_geo_path_test.go",
    "dns/patch_android.go", "dns/patch_clear.go", "dns/flclash_system_dns_test.go",
    "tunnel/connection.go", "tunnel/flclash_udp_sender_test.go",
    "tunnel/flclash_dial_failure_test.go",
    *(f"adapter/outboundgroup/{name}" for name in (
        *changes, "flclash_failure_gate.go", "flclash_failure_gate_test.go",
    )),
]
verified = [*managed, "config/config.go", "tunnel/patch.go", "tunnel/tunnel.go"]
input_hashes = {p.name: digest(p) for p in inputs}

if input_hashes != lock["inputs"] or set(lock["sources"]) != set(verified):
    raise SystemExit("Mihomo recovery inputs differ from the reviewed lock")

def verified_sources():
    return all((root / name).is_file() and digest(root / name) == expected
               for name, expected in lock["sources"].items())

if verified_sources():
    print("Verified pinned Mihomo recovery source extension")
    raise SystemExit(0)

dirty = subprocess.check_output(
    ["git", "-C", str(root), "status", "--porcelain", "--untracked-files=all", "--", *verified],
    text=True,
)
if dirty.strip():
    raise SystemExit("Mihomo recovery sources differ from both the pin and the verified overlay; use a clean submodule")

out = {}

def put_text(path, text):
    out[path] = text.encode("utf-8")

def copy_file(source, target):
    out[target] = source.read_bytes()
# The pinned revision already includes the correct Windows NCSI probe names.
ncsi = (root / "config/config.go").read_text(encoding="utf-8")
for domain in ("dns.msftncsi.com", "www.msftncsi.com"):
    if ncsi.count(f'"{domain}"') != 1:
        raise SystemExit("Mihomo NCSI default source changed")

# The pinned revision supplies the final TCP/UDP dial-failure hook itself.
# Keep checking the two delivery points and run the existing host fixture.
tunnel_patch = (root / "tunnel/patch.go").read_text(encoding="utf-8")
tunnel_source = (root / "tunnel/tunnel.go").read_text(encoding="utf-8")
if (
    tunnel_patch.count("type DialFailureNotify") != 1
    or tunnel_patch.count("var DefaultDialFailureNotify") != 1
    or tunnel_patch.count("func notifyDialFailure") != 1
    or tunnel_source.count("notifyDialFailure(metadata, rule, proxy, err)") != 2
):
    raise SystemExit("Mihomo dial-failure hook changed")

# Unified latency optionally sends a second HEAD. A failed optional sample
# must not inflate the first successful sample by its entire timeout.
adapter_path = root / "adapter/adapter.go"
adapter_source = adapter_path.read_text(encoding="utf-8")
for old, new in (
    ("\t_ = resp.Body.Close()\n\n\tif unifiedDelay {", "\t_ = resp.Body.Close()\n\telapsed := time.Since(start)\n\n\tif unifiedDelay {"),
    ("\t\t\tstart = second", "\t\t\telapsed = time.Since(second)"),
    ("t = uint16(time.Since(start) / time.Millisecond)", "t = uint16(elapsed / time.Millisecond)"),
):
    if adapter_source.count(old) != 1:
        raise SystemExit("Mihomo unified delay source changed")
    adapter_source = adapter_source.replace(old, new, 1)
put_text(adapter_path, adapter_source)

# MMDB discovery must not overwrite the protobuf GeoIP.dat filename.
# With both packaged resources present, doing so makes a subsequent GEOIP
# rule try to decode GEOIP.metadb as a protobuf, failing configuration load.
geo_path = root / "constant/path.go"
geo_source = geo_path.read_text(encoding="utf-8")
old = '''strings.EqualFold(fi.Name(), "GEOIP.metadb") {
				GeoipName = fi.Name()
				return P.Join(p.homeDir, fi.Name())
'''
new = '''strings.EqualFold(fi.Name(), "GEOIP.metadb") {
				return P.Join(p.homeDir, fi.Name())
'''
if geo_source.count(old) != 1:
    raise SystemExit("Mihomo MMDB discovery source changed")
put_text(geo_path, geo_source.replace(old, new, 1))
copy_file(here / "flclash_geo_path_test.go", root / "constant/flclash_geo_path_test.go")

group = root / "adapter/outboundgroup"
updated = {}
for name, replacements in changes.items():
    path = group / name
    text = path.read_text(encoding="utf-8")
    for old, new in replacements:
        if text.count(old) != 1:
            raise SystemExit("Mihomo source changed: " + name)
        text = text.replace(old, new, 1)
    updated[path] = text
for path, text in updated.items():
    put_text(path, text)
for name in ("flclash_failure_gate.go", "flclash_failure_gate_test.go"):
    copy_file(here / name, group / name)
# Android publishes the system resolver list while DNS workers read it.
# Publish immutable snapshots; a reader may finish using the previous list.
android_dns = root / "dns/patch_android.go"
text = android_dns.read_text(encoding="utf-8")
for old, new in [
    ('import (\n', 'import (\n\t"sync/atomic"\n\n'),
    ('var systemResolver []dnsClient', 'var systemResolver atomic.Pointer[[]dnsClient]'),
    ('\tif len(addr) == 0 {\n\t\tsystemResolver = nil\n\t}\n\n', ''),
    ('\tsystemResolver = transform(ns, nil)', '\tclients := transform(ns, nil)\n\tsystemResolver.Store(&clients)'),
    ('\treturn systemResolver, nil', '\tif clients := systemResolver.Load(); clients != nil {\n\t\treturn *clients, nil\n\t}\n\treturn nil, nil'),
    ('\tfor _, r := range systemResolver {', '\tclients, _ := c.getDnsClients()\n\tfor _, r := range clients {'),
]:
    if text.count(old) != 1:
        raise SystemExit("Mihomo Android DNS source changed")
    text = text.replace(old, new, 1)
put_text(android_dns, text)

# The upstream SystemResolver is a plain *Resolver, not a Resolvers wrapper.
# ClearAll must reach it as well as the profile DNS and its bootstrap clients.
clear = root / "dns/patch_clear.go"
text = clear.read_text(encoding="utf-8")
old = """\t\tif rs, ok := r.(Resolvers); ok {
\t\t\tpending = append(pending, rs.Resolver, rs.ProxyResolver, rs.DirectResolver)
\t\t}"""
new = """\t\tswitch rs := r.(type) {
\t\tcase Resolvers:
\t\t\tpending = append(pending, rs.Resolver, rs.ProxyResolver, rs.DirectResolver)
\t\tcase *Resolver:
\t\t\tpending = append(pending, rs)
\t\t}"""
if text.count(old) != 1:
    raise SystemExit("Mihomo DNS clear source changed")
put_text(clear, text.replace(old, new, 1))
copy_file(here / "flclash_system_dns_test.go", root / "dns/flclash_system_dns_test.go")
# A concurrent sender could enqueue after cancellation and after the final
# drain, retaining packet buffers that never reach UDPPacket.Drop.
udp = root / "tunnel/connection.go"
text = udp.read_text(encoding="utf-8")
old = """func (s *packetSender) Send(packet C.PacketAdapter) {
	select {
	case <-s.ctx.Done():
		packet.Drop() // sender closed before Send()
		return
	default:
	}

	select {
	case s.ch <- packet:
		// put ok, so don't drop packet, will process by other side of chan
	case <-s.ctx.Done():
		packet.Drop() // sender closed when putting data to chan
	default:
		packet.Drop() // chan is full
	}
}

func (s *packetSender) Close() {
	s.cancel()
	s.dropAll()
}"""
new = """func (s *packetSender) Send(packet C.PacketAdapter) {
	// Serialize the nonblocking enqueue with cancellation. A select can
	// otherwise choose a ready send after Close has already drained the queue.
	s.sendMu.Lock()
	if s.ctx.Err() == nil {
		select {
		case s.ch <- packet:
			s.sendMu.Unlock()
			return
		default:
		}
	}
	s.sendMu.Unlock()
	packet.Drop()
}

func (s *packetSender) Close() {
	s.sendMu.Lock()
	s.cancel()
	s.sendMu.Unlock()
	s.dropAll()
}"""
field = "\tch     chan C.PacketAdapter\n"
if text.count(old) != 1 or text.count(field) != 1:
    raise SystemExit("Mihomo UDP sender source changed")
text = text.replace(field, field + "\tsendMu sync.Mutex\n", 1)
put_text(udp, text.replace(old, new, 1))
copy_file(here / "flclash_udp_sender_test.go", root / "tunnel/flclash_udp_sender_test.go")

copy_file(here / "flclash_dial_failure_test.go", root / "tunnel/flclash_dial_failure_test.go")

if set(out) != {root / name for name in managed}:
    raise SystemExit("Mihomo recovery manifest does not cover all patched sources")
for path, content in out.items():
    name = path.relative_to(root).as_posix()
    if hashlib.sha256(content.replace(b"\r\n", b"\n")).hexdigest() != lock["sources"][name]:
        raise SystemExit("Unexpected Mihomo patch output: " + name)
for path, content in out.items():
    path.write_bytes(content)
if not verified_sources():
    raise SystemExit("Mihomo recovery source verification failed")

print("Applied Mihomo failure recovery, DNS, GeoIP, UDP and dial-failure extensions")
