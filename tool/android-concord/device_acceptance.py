#!/usr/bin/env python3
"""Validate an installed, same-build diagnostic pair and run an opt-in full-device test."""
import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

PACKAGE = "com.follow.clash.dev"
RUNNER = PACKAGE + ".test/com.follow.clash.MihomoProcessProbeInstrumentation"
APKS = {
    "FIC-Concord-ARM64-diagnostic.apk": PACKAGE,
    "FIC-Concord-ARM64-androidTest.apk": PACKAGE + ".test",
}
PHASES = (
    ("mihomo-initial", "mihomo"),
    ("preflight-rejected", "mihomo"),
    ("concord-1", "concord"),
    ("mihomo-restored", "mihomo"),
    ("concord-2", "concord"),
)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def load_pair(directory, expected_sha):
    pair = json.loads((directory / "pair.json").read_text(encoding="utf-8"))
    check(re.fullmatch("[0-9a-f]{40}", expected_sha) and pair["sourceSha"] == expected_sha,
          "unexpected source commit")
    check(pair["app"] == PACKAGE and pair["runner"] == RUNNER and
          pair["testClass"] == "com.follow.clash.ConcordVpnAcceptance" and
          pair["release"] is False and pair["deviceAcceptance"] == "NOT_RUN",
          "not a Concord diagnostic pair")
    check(set(pair["sha256"]) == set(APKS) and
          re.fullmatch("[0-9a-f]{64}", pair["debugCertificateSha256"]), "incomplete APK metadata")
    for name in APKS:
        digest = hashlib.sha256()
        with (directory / name).open("rb") as apk:
            for chunk in iter(lambda: apk.read(1024 * 1024), b""):
                digest.update(chunk)
        check(digest.hexdigest() == pair["sha256"][name], "local APK differs from diagnostic pair")
    return pair


def parse_result(log):
    lines = log.splitlines()

    def field(key):
        prefix = "INSTRUMENTATION_RESULT: " + key + "="
        values = [line[len(prefix):] for line in lines if line.startswith(prefix)]
        check(len(values) == 1, "missing or duplicate " + key)
        return values[0]

    codes = [line for line in lines if line.startswith("INSTRUMENTATION_CODE:")]
    checkpoint = field("checkpoint")
    if checkpoint not in {name for name, _ in PHASES} | {"preflight", "consent", "stop", "cleanup", "complete"}:
        checkpoint = "unknown"
    check(codes == ["INSTRUMENTATION_CODE: -1"] and checkpoint == "complete" and
          not any(line.startswith(("INSTRUMENTATION_FAILED:", "INSTRUMENTATION_ABORTED:")) for line in lines),
          "instrumentation failed at " + checkpoint + "; verify VPN removal on the device")
    check(field("stream") == "PASS: live Concord VPN acceptance", "wrong acceptance mode")
    rows = json.loads(field("acceptanceJson"))
    check(isinstance(rows, list) and len(rows) == len(PHASES) + 1, "missing or extra phases")
    for row, (name, owner) in zip(rows, PHASES):
        check(set(row) == {"phase", "owner", "pid", "network", "tlsMs", "dnsMs"} and
              row["phase"] == name and row["owner"] == owner, "unexpected phase or owner")
        check(all(type(row[key]) is int and row[key] > 0 for key in ("pid", "network")),
              "invalid process or network")
        check(all(type(row[key]) is int and 0 <= row[key] < 180_000 for key in ("tlsMs", "dnsMs")),
              "invalid HTTPS or DNS evidence")
    for key in ("pid", "network"):
        check(rows[0][key] == rows[1][key], "preflight disrupted the incumbent")
        check(len({row[key] for row in rows[1:-1]}) == len(PHASES) - 1, "stale " + key)
    check(rows[-1] == {"phase": "stopped", "cleanup": True} and rows[-1]["cleanup"] is True,
          "missing confirmed teardown")
    return rows


def check_device(shell, pair):
    check(shell("getprop", "ro.product.cpu.abi") == "arm64-v8a", "native ARM64 required")
    check(int(shell("getprop", "ro.build.version.sdk")) >= 29, "Android API 29+ required")
    check(shell("settings", "--user", "current", "get", "secure", "always_on_vpn_app") == "null" and
          shell("settings", "--user", "current", "get", "secure", "always_on_vpn_lockdown") in ("null", "0"),
          "requires a dedicated device without always-on or lockdown VPN")
    for name, package in APKS.items():
        installed = shell("pm", "path", "--user", "current", package)
        match = re.fullmatch(r"package:(/data/app/[A-Za-z0-9_/+=.~\-]+/base\.apk)", installed)
        check(match and ".." not in match[1], "expected one installed debug APK per package")
        check(shell("sha256sum", match[1]).split()[:1] == [pair["sha256"][name]],
              "installed APK differs from diagnostic pair")


def run(adb, pair, *, ask_consent=False):
    def shell(*args):
        return subprocess.check_output(adb + ["shell", *args], timeout=15, text=True,
                                       stderr=subprocess.DEVNULL).strip()

    check_device(shell, pair)
    idle = subprocess.run(adb + ["shell", "pidof", PACKAGE, PACKAGE + ":mihomo",
                                 PACKAGE + ":concord", PACKAGE + ":singbox", PACKAGE + ":mihomo_probe"],
                          capture_output=True, timeout=15)
    check(idle.returncode == 1 and not idle.stdout.strip() and not idle.stderr.strip(),
          "stop the diagnostic app and its services before running instrumentation")
    command = adb + ["shell", "am", "instrument", "--user", "current", "-w", "-r",
                     "-e", "concordVpn", "true", "-e", "confirmFullDevice", "true"]
    if ask_consent:
        command += ["-e", "askVpnConsent", "true"]
    result = subprocess.run(command + [RUNNER], capture_output=True, text=True, timeout=310)
    check(result.returncode == 0, "ADB failed; verify VPN removal on the device")
    return {"sourceSha": pair["sourceSha"], "sha256": pair["sha256"], "phases": parse_result(result.stdout)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--source-sha", required=True, help="40-character commit independently checked in Actions")
    parser.add_argument("--serial", required=True, help="ADB serial of the dedicated test device")
    parser.add_argument("--ask-vpn-consent", action="store_true", help="allow the system VPN prompt; tap manually")
    parser.add_argument("--confirm-full-device", action="store_true",
                        help="confirm a clean dedicated device, no existing VPN and temporary full routing")
    args = parser.parse_args()
    if not args.confirm_full_device or not args.serial.strip():
        parser.error("read device-acceptance.md, choose a dedicated device, then pass --confirm-full-device")
    try:
        pair = load_pair(args.artifact, args.source_sha)
        print(json.dumps(run(["adb", "-s", args.serial], pair, ask_consent=args.ask_vpn_consent), indent=2))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        message = str(exc) if type(exc) is ValueError else type(exc).__name__
        print("FAIL:", message, "Check that the device VPN is stopped.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
