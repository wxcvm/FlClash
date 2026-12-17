"""Offline parser, dual-APK identity and guard tests. Never contacts an ADB device."""
import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from unittest.mock import patch

import device_acceptance as acceptance


def phases():
    rows = [{"phase": phase, "owner": owner, "pid": 123 + max(0, index-1),
             "network": 9876 + max(0, index-1), "tlsMs": 4, "dnsMs": 5}
            for index, (phase, owner) in enumerate(acceptance.PHASES)]
    return rows + [{"phase": "stopped", "cleanup": True}]


def raw(rows):
    return ("INSTRUMENTATION_RESULT: stream=PASS: live Concord VPN acceptance\n\n"
            "INSTRUMENTATION_RESULT: checkpoint=complete\n"
            f"INSTRUMENTATION_RESULT: acceptanceJson={json.dumps(rows)}\n"
            "INSTRUMENTATION_CODE: -1\n")


class DeviceAcceptanceTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)
        sums = {}
        for name in acceptance.APKS:
            (self.path / name).write_bytes(name.encode())
            sums[name] = hashlib.sha256(name.encode()).hexdigest()
        self.pair = dict(sourceSha="a" * 40, app=acceptance.PACKAGE, runner=acceptance.RUNNER,
                         testClass="com.follow.clash.ConcordVpnAcceptance", release=False,
                         deviceAcceptance="NOT_RUN", debugCertificateSha256="b" * 64, sha256=sums)
        (self.path / "pair.json").write_text(json.dumps(self.pair), encoding="utf-8")
        self.responses = {
            ("getprop", "ro.product.cpu.abi"): "arm64-v8a",
            ("getprop", "ro.build.version.sdk"): "35",
            ("settings", "--user", "current", "get", "secure", "always_on_vpn_app"): "null",
            ("settings", "--user", "current", "get", "secure", "always_on_vpn_lockdown"): "0",
        }
        for name, package in acceptance.APKS.items():
            path = f"/data/app/~~example==/{package}-id/base.apk"
            self.responses["pm", "path", "--user", "current", package] = "package:" + path
            self.responses["sha256sum", path] = sums[name] + "  " + path

    def test_accept_only_matching_new_pair(self):
        self.assertEqual(acceptance.load_pair(self.path, "a" * 40), self.pair)
        with self.assertRaises(ValueError):
            acceptance.load_pair(self.path, "c" * 40)
        (self.path / next(iter(acceptance.APKS))).write_bytes(b"wrong build")
        with self.assertRaises(ValueError):
            acceptance.load_pair(self.path, "a" * 40)

    def test_wrong_package_runner_or_release_forbidden(self):
        for key, value in (("runner", "other"), ("release", True), ("app", "com.follow.clash"),
                           ("testClass", "old"), ("deviceAcceptance", "PASS"), ("debugCertificateSha256", "")):
            with self.subTest(key=key), self.assertRaises(ValueError):
                (self.path / "pair.json").write_text(json.dumps({**self.pair, key: value}), encoding="utf-8")
                acceptance.load_pair(self.path, "a" * 40)

    def test_preflight_blocks_unsafe_or_unknown_device(self):
        acceptance.check_device(lambda *k: self.responses[k], self.pair)
        changes = {"ro.product.cpu.abi": "x86_64", "ro.build.version.sdk": "28",
                   "always_on_vpn_app": "com.example.other", "always_on_vpn_lockdown": "1"}
        for key in self.responses:
            invalid = changes.get(key[-1], "package:/data/app/x;echo/base.apk" if key[0] == "pm" else "0" * 64)
            with self.subTest(key=key), self.assertRaises(ValueError):
                acceptance.check_device(lambda *k: invalid if k == key else self.responses[k], self.pair)

    def test_opt_in_required_before_adb(self):
        with patch.object(sys, "argv", ["test", "--serial", "fixture", "--source-sha", "a" * 40,
                                        "--artifact", str(self.path)]), patch.object(acceptance, "run") as run:
            with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
                acceptance.main()
            run.assert_not_called()

    def test_command_and_no_automatic_device_mutations(self):
        adb = ["adb", "-s", "fixture"]
        def shell(cmd, **kwargs):
            self.assertEqual(cmd[:4], adb + ["shell"])
            return self.responses[tuple(cmd[4:])]
        with patch.object(subprocess, "check_output", side_effect=shell), patch.object(
            subprocess, "run", side_effect=[subprocess.CompletedProcess([], 1, b"", b""),
                                            subprocess.CompletedProcess([], 0, raw(phases()), "")]
        ) as commands:
            self.assertEqual(acceptance.run(adb, self.pair)["phases"], phases())
            self.assertEqual(commands.call_count, 2)
            self.assertEqual(commands.call_args_list[0].args[0][:5], adb + ["shell", "pidof"])
            self.assertEqual(commands.call_args.args[0], adb + [
                "shell", "am", "instrument", "--user", "current", "-w", "-r", "-e", "concordVpn",
                "true", "-e", "confirmFullDevice", "true", acceptance.RUNNER])

    def test_consent_prompt_only_on_request(self):
        def shell(cmd, **kwargs):
            return self.responses[tuple(cmd[4:])]
        with patch.object(subprocess, "check_output", side_effect=shell), patch.object(
            subprocess, "run", side_effect=[subprocess.CompletedProcess([], 1, b"", b""),
                                            subprocess.CompletedProcess([], 0, raw(phases()), "")]
        ) as commands:
            acceptance.run(["adb", "-s", "fixture"], self.pair, ask_consent=True)
            self.assertEqual(commands.call_args.args[0][-4:], ["-e", "askVpnConsent", "true", acceptance.RUNNER])

    def test_live_debug_process_or_unknown_state_blocks_instrumentation(self):
        for code, out, err in ((0, b"1", b""), (1, b"", b"denied"), (127, b"", b"")):
            with patch.object(acceptance, "check_device"), patch.object(
                subprocess, "run", return_value=subprocess.CompletedProcess([], code, out, err)
            ) as commands, self.assertRaises(ValueError):
                try:
                    acceptance.run(["adb", "-s", "fixture"], self.pair)
                finally:
                    self.assertEqual(commands.call_count, 1)

    def test_incomplete_or_ambiguous_output_cannot_pass(self):
        valid = raw(phases())
        self.assertEqual(acceptance.parse_result(valid), phases())
        for invalid in (valid + valid, valid.replace("CODE: -1", "CODE: 0"),
                        valid.replace("Concord", "dual-core"), valid.replace("complete", "cleanup"),
                        valid + "INSTRUMENTATION_FAILED: test\n", raw(phases()[:-1])):
            with self.assertRaises(ValueError):
                acceptance.parse_result(invalid)

    def test_rejected_stale_and_unproven_traffic(self):
        for index, field, invalid in (
            (0, "owner", "concord"), (1, "pid", 900), (1, "network", 888),
            (2, "pid", 123), (2, "network", 9876), (2, "tlsMs", True), (2, "dnsMs", -1),
            (3, "phase", "stopped"), (4, "pid", 124), (4, "network", 9877),
            (5, "cleanup", False), (5, "cleanup", 1),
        ):
            with self.subTest(index=index, field=field), self.assertRaises(ValueError):
                rows = phases()
                rows[index][field] = invalid
                acceptance.parse_result(raw(rows))


if __name__ == "__main__":
    unittest.main()
