"""Check the published UI on a disposable Android emulator, without a subscription."""
import json
import os
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path


PACKAGE = os.environ.get("FLCLASH_TEST_PACKAGE", "com.follow.clash")
COMPONENT = PACKAGE + "/com.follow.clash.MainActivity"


def adb(*args):
    return subprocess.check_output(["adb", *map(str, args)])


def shell(*args):
    return adb("shell", *args).decode().strip()


def snapshot(stage):
    time.sleep(1.5)
    path = Path("reentry") / stage
    path.with_suffix(".png").write_bytes(adb("exec-out", "screencap", "-p"))
    shell("uiautomator", "dump", "/sdcard/flclash.xml")
    xml = adb("exec-out", "cat", "/sdcard/flclash.xml")
    path.with_suffix(".xml").write_bytes(xml)
    return ET.fromstring(xml)


def find(root, label):
    for node in root.iter("node"):
        if label in (node.get("text", "") + node.get("content-desc", "")):
            return node
    return None


def tap(root, label):
    node = find(root, label)
    if node is None:
        raise RuntimeError(f"Cannot locate {label}")
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.attrib["bounds"]))
    shell("input", "tap", (x1+x2)//2, (y1+y2)//2)


def check():
    if shell("getprop", "ro.kernel.qemu") != "1":
        raise RuntimeError("Requires an emulator")
    config = {
        "inbounds": [{"type": "tun", "tag": "test", "address": ["172.19.0.1/30"],
                      "auto_route": True, "route_address": ["192.0.2.0/24", "172.19.0.2/32"],
                      "dns_mode": "hijack", "dns_address": ["172.19.0.2"], "stack": "system"}],
        "dns": {"servers": [{"type": "local", "tag": "android"}], "final": "android"},
        "outbounds": [{"type": "direct", "tag": "direct"}],
        "route": {"auto_detect_interface": True, "default_domain_resolver": "android",
                  "rules": [{"port": 53, "action": "hijack-dns"}], "final": "direct"},
    }
    file = Path("FlClashTest.json")
    file.write_text(json.dumps(config))
    adb("push", file, "/sdcard/Download/FlClashTest.json")
    shell("am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE",
          "-d", "file:///sdcard/Download/FlClashTest.json")
    width, height = map(int, re.findall(r"(\d+)x(\d+)", shell("wm", "size"))[-1])
    for i in range(3):
        shell("input", "swipe", width//2, height*8//10, width//2, height//4, 550)
        root = snapshot(f"options-{i}")
        if find(root, "从 JSON 文件启动") is not None:
            break
    tap(root, "从 JSON 文件启动")
    root = snapshot("picker")
    if find(root, "FlClashTest") is None:
        tap(root, "Show roots")
        tap(snapshot("roots"), "Downloads")
        root = snapshot("downloads")
    tap(root, "FlClashTest")
    root = snapshot("consent")
    if any(node.get("package") == "com.android.vpndialogs" for node in root.iter("node")):
        tap(root, "OK")
    time.sleep(3)
    root = snapshot("started")
    if find(root, "内核管理") is not None and find(root, "停止 sing-box") is not None:
        if find(root, "sing-box 已启动") is None:
            raise RuntimeError("The switch sheet did not confirm startup")
        shell("input", "keyevent", "KEYCODE_BACK")
        root = snapshot("native-home")
    if find(root, "sing-box 正在运行") is None:
        raise RuntimeError("Native runtime not confirmed")
    pid = shell("pidof", "-s", PACKAGE)
    shell("input", "keyevent", "KEYCODE_HOME")
    time.sleep(2)
    shell("am", "start", "-W", "-a", "android.intent.action.MAIN",
          "-c", "android.intent.category.LAUNCHER", "-f", "0x10200000",
          "-n", COMPONENT)
    root = snapshot("running-resume")
    if shell("pidof", "-s", PACKAGE) != pid or find(root, "sing-box 正在运行") is None:
        raise RuntimeError("VPN ownership lost on resume")
    tap(root, "停止 sing-box")
    time.sleep(3)
    root = snapshot("stopped")
    if find(root, "内核管理") is None or find(root, "sing-box 正在运行") is not None:
        raise RuntimeError("Could not return to the dashboard")
    print("Verified native JSON import, VPN start, active re-entry and stop")


if __name__ == "__main__":
    check()
