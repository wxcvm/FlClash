"""Verify the matching debug instrumentation package; this never runs a VPN."""
import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path

APP = "com.follow.clash.dev"
RUNNER = "com.follow.clash.MihomoProcessProbeInstrumentation"
CASE = "com.follow.clash.ConcordVpnAcceptance"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def records(tree, element):
    """Read only the direct attributes of each element from build-tools 36 aapt2."""
    result = []
    current = None
    for line in tree.splitlines():
        line = line.strip()
        if line.startswith("E: "):
            current = {} if line.split()[1] == element else None
            if current is not None:
                result.append(current)
        elif current is not None and line.startswith("A: "):
            key, _, value = line[3:].partition("=")
            key = key.removeprefix("http://schemas.android.com/apk/res/android:").split("(")[0]
            current[key] = value.partition(" (Raw: ")[0].strip('"')
    return result


def only(items, label):
    found = list(items)
    require(len(found) == 1, f"expected exactly one {label}")
    return found[0]


def check_manifests(app, test):
    for tree, package in [(app, APP), (test, APP + ".test")]:
        manifest = only(records(tree, "manifest"), "manifest")
        require(manifest.get("package") == package, f"wrong package, expected {package}")
    require(only(records(app, "application"), "application").get("debuggable") == "true",
            "only the debug app may be instrumented")
    runner = only(records(test, "instrumentation"), "instrumentation")
    require(runner.get("targetPackage") == APP and runner.get("name") == RUNNER,
            "wrong instrumentation runner or target")
    activity = only((a for a in records(app, "activity") if
                     a.get("name") == "com.follow.clash.VpnAcceptanceActivity"), "acceptance activity")
    require(activity.get("exported") == "false" and activity.get("enabled", "true") == "true",
            "acceptance activity must remain private and enabled")
    providers = {p.get("authorities") for p in records(app, "provider")}
    require({APP + ".updates", APP + ".files"} <= providers, "wrong application provider authorities")
    services = records(app, "service")
    probe = only((s for s in services if s.get("name") ==
                  "com.follow.clash.service.MihomoProcessProbeService"), "debug probe")
    require(probe.get("enabled") == "false", "do not enable the separate IPC probe")
    for name, process in [("MihomoCoreService", ":mihomo"), ("ProxyService", ":mihomo"),
                          ("VpnService", ":mihomo"), ("ConcordVpnService", ":concord")]:
        service = only((s for s in services if s.get("name") == "com.follow.clash.service." + name), name)
        require(service.get("enabled", "true") == "true" and service.get("exported") == "false"
                and service.get("process") == process, f"{name} not private and active in {process}")
        if name.endswith("VpnService"):
            require(service.get("permission") == "android.permission.BIND_VPN_SERVICE",
                    f"missing VPN service permission: {name}")


def debug_cert(signature):
    require("Number of signers: 1" in signature.splitlines(), "expected one signer")
    require(re.search(r"^Signer #1 certificate DN: .*?\bCN=Android Debug(?:,|$)", signature, re.M),
            "not an Android Debug certificate")
    return only(re.findall(r"^Signer #1 certificate SHA-256 digest: ([a-fA-F0-9]{64})$",
                           signature, re.M), "signer digest").lower()


def verify(bt, app, test, source):
    require(re.fullmatch("[0-9a-f]{40}", source), "invalid source commit")

    def run(tool, *args):
        return subprocess.check_output([bt / tool, *args], text=True)

    certs, trees, hashes = [], [], {}
    for apk, prefix in [(app, ""), (test, "test-")]:
        signature = run("apksigner", "verify", "--verbose", "--print-certs", apk)
        certs.append(debug_cert(signature))
        tree = run("aapt2", "dump", "xmltree", "--file", "AndroidManifest.xml", apk)
        trees.append(tree)
        for name, text in [("signature", signature), ("manifest", tree),
                           ("badging", run("aapt", "dump", "badging", apk))]:
            (apk.parent / f"{prefix}{name}.txt").write_text(text, encoding="utf-8")
        with apk.open("rb") as stream:
            hashes[apk.name] = hashlib.file_digest(stream, "sha256").hexdigest()

    require(certs[0] == certs[1], "different app and test certificates")
    check_manifests(*trees)
    classes = re.findall(r"^\s*Class descriptor\s*:\s*'L([^']+);'", run("dexdump", test), re.M)
    for cls in (RUNNER, CASE):
        require(classes.count(cls.replace(".", "/")) == 1, f"missing or duplicate class: {cls}")
    return {"sourceSha": source, "app": APP, "runner": APP + ".test/" + RUNNER,
            "testClass": CASE, "debugCertificateSha256": certs[0], "sha256": hashes,
            "deviceAcceptance": "NOT_RUN", "release": False}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tools", type=Path)
    parser.add_argument("app", type=Path)
    parser.add_argument("test", type=Path)
    parser.add_argument("source")
    args = parser.parse_args()
    try:
        print(json.dumps(verify(args.tools, args.app, args.test, args.source), indent=2))
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"Android diagnostic pair rejected: {exc}\n")
