#!/usr/bin/env bash
set -euo pipefail
[[ "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" == 1 ]] || exit 2
pkg=${FLCLASH_TEST_PACKAGE:-com.follow.clash}
[[ "$pkg" == com.follow.clash || "$pkg" == com.follow.clash.dev ]]
component="$pkg/com.follow.clash.MainActivity"
mkdir -p reentry
finish() {
  adb shell settings put global always_finish_activities 0
  adb logcat -d -b crash >reentry/crash.txt
  adb shell dumpsys activity exit-info "$pkg" >reentry/exit-info.txt
  adb exec-out screencap -p >reentry/final.png
}
trap finish EXIT
adb install -g "$1"
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
launch() {
  adb shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n "$component" >reentry/"$1".txt
  grep -q 'Status: ok' reentry/"$1".txt
  sleep "$2"
  adb shell dumpsys activity activities >reentry/activity.txt
  grep -E '(topResumedActivity|mResumedActivity)' reentry/activity.txt | grep -F -e "$component" -e "$pkg/.MainActivity"
  pid=$(adb shell pidof -s "$pkg" | tr -d '\r')
  test -n "$pid"
  echo "$1 pid=$pid"
}
launch initial 8
initial=$pid
adb exec-out screencap -p >reentry/initial.png
for pass in warm recreate; do
  if [[ $pass == recreate ]]; then
    adb shell settings put global always_finish_activities 1
  fi
  for i in {1..5}; do
    adb shell input keyevent KEYCODE_HOME
    sleep 2
    launch "$pass-$i" 3
    test "$pid" = "$initial"
  done
done
adb shell settings put global always_finish_activities 0
adb logcat -d -b crash >reentry/crash.txt
if grep -Eq 'Process: com.follow.clash|>>> com.follow.clash' reentry/crash.txt; then
  cat reentry/crash.txt
  exit 1
fi
adb shell uiautomator dump /sdcard/flclash.xml
adb exec-out cat /sdcard/flclash.xml >reentry/home.xml
grep -q "package=\"$pkg\"" reentry/home.xml
echo 'Passed 5 warm launches and 5 Activity recreation launches'
python3 - <<'PY'
import re
import subprocess
import xml.etree.ElementTree as ET

for node in ET.parse("reentry/home.xml").iter("node"):
    label = node.get("content-desc", "") + node.get("text", "")
    if "内核状态" not in label and "内核管理" not in label:
        continue
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.attrib["bounds"]))
    subprocess.run(["adb", "shell", "input", "tap", str((x1+x2)//2), str((y1+y2)//2)], check=True)
    break
else:
    raise SystemExit("No Android core entry in the dashboard")
PY
sleep 3
adb exec-out screencap -p >reentry/core.png
adb shell uiautomator dump /sdcard/flclash.xml
adb exec-out cat /sdcard/flclash.xml >reentry/core.xml
if grep -Eq '未检测到原生组件|当前安装包不支持|未安装此内核' reentry/core.xml; then exit 1; fi
if [[ "$pkg" == com.follow.clash.dev ]]; then
  python3 - <<'PY'
import xml.etree.ElementTree as ET

nodes = list(ET.parse("reentry/core.xml").iter("node"))
labels = {line.strip() for node in nodes for key in ("text", "content-desc")
          for line in node.get(key, "").splitlines()}
required = {"Core", "Default core", "Connect with Concord", "Check compatibility"}
missing = sorted(required - labels)
if missing:
    raise SystemExit("Candidate core UI missing: " + ", ".join(missing))
PY
  echo 'Verified candidate Concord controls; starting isolated local-profile VPN test'
  python3 - <<'PY'
import os, re, subprocess, time, tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

pkg = os.environ["FLCLASH_TEST_PACKAGE"]
assert pkg == "com.follow.clash.dev"

def adb(*args):
    return subprocess.check_output(["adb", *map(str,args)], timeout=25).decode(errors="replace").strip()

def snapshot(stage):
    adb("shell","uiautomator","dump","/sdcard/flclash.xml")
    xml=adb("exec-out","cat","/sdcard/flclash.xml")
    Path("reentry", "concord-"+stage+".xml").write_text(xml)
    return list(ET.fromstring(xml).iter("node"))

def node(nodes, label):
    return next((n for n in nodes if label in {
        line.strip() for k in ("text","content-desc") for line in n.get(k,"").splitlines()
    }), None)

def tap(nodes,label):
    target=node(nodes,label)
    if target is None:
        raise RuntimeError("Missing control: "+label)
    x1,y1,x2,y2=map(int,re.findall(r"\d+",target.attrib["bounds"]))
    adb("shell","input","tap",(x1+x2)//2,(y1+y2)//2)
    time.sleep(2)

def assert_active(nodes):
    if not all(node(nodes,k) is not None for k in ("Concord","已启动","Disconnect")):
        raise RuntimeError("Runtime did not acknowledge Concord as STARTED")
    # This notification is promoted only after ConcordVpnSession.start returns successfully.
    notes=adb("shell","dumpsys","notification","--noredact")
    records=re.split(r"(?=NotificationRecord\()",notes)
    if not any(("pkg="+pkg+" ") in rec and "Concord VPN is running" in rec for rec in records):
        raise RuntimeError("App-owned Concord foreground acknowledgement missing")

assert adb("shell","getprop","ro.kernel.qemu") == "1"
with tempfile.TemporaryDirectory() as d:
    fixture=Path(d,"ConcordLocalSmoke.yaml")
    fixture.write_text("mode: rule\nallow-lan: false\nproxies: []\nproxy-groups: []\nrules:\n  - MATCH,REJECT\n")
    adb("push",fixture,"/sdcard/Download/ConcordLocalSmoke.yaml")
adb("shell","am","broadcast","-a","android.intent.action.MEDIA_SCANNER_SCAN_FILE",
    "-d","file:///sdcard/Download/ConcordLocalSmoke.yaml")
tap(snapshot("core"),"Profile")
tap(snapshot("profiles"),"Add profile")
tap(snapshot("add-profile"),"File")
docs=snapshot("finder")
if node(docs,"ConcordLocalSmoke.yaml") is None:
    tap(docs,"Show roots")
    tap(snapshot("roots"),"Downloads")
    docs=snapshot("downloads")
tap(docs,"ConcordLocalSmoke.yaml")
profiles=snapshot("imported")
if node(profiles,"ConcordLocalSmoke.yaml") is None:
    raise RuntimeError("Synthetic local profile was not imported")
tap(profiles,"Dashboard")
dashboard=snapshot("dashboard-after-import")
entry=next((label for label in ("内核状态","内核管理") if node(dashboard,label) is not None), None)
if entry is None:
    # The initial dashboard selector also allows a multiline combined node.
    entry=next((line.strip() for n in dashboard for key in ("text","content-desc")
                for line in n.get(key,"").splitlines()
                if "内核状态" in line or "内核管理" in line), None)
if entry is None:
    raise RuntimeError("No core entry on Dashboard after profile import")
tap(dashboard,entry)
core=snapshot("ready")
if node(core,"ConcordLocalSmoke.yaml") is None:
    raise RuntimeError("Imported profile is not selected in Core")
tap(core,"Connect with Concord")
consent=snapshot("consent")
if any(n.get("package")=="com.android.vpndialogs" for n in consent):
    tap(consent,"OK")
time.sleep(6)
assert_active(snapshot("started"))
pid=adb("shell","pidof","-s",pkg)
adb("shell","input","keyevent","KEYCODE_HOME")
time.sleep(2)
adb("shell","am","start","-W","-a","android.intent.action.MAIN","-c",
    "android.intent.category.LAUNCHER","-f","0x10200000","-n",pkg+"/com.follow.clash.MainActivity")
resumed=snapshot("resumed")
assert adb("shell","pidof","-s",pkg)==pid, "Foreground process changed on re-entry"
assert_active(resumed)
tap(resumed,"Disconnect")
time.sleep(5)
stopped=snapshot("stopped")
if node(stopped,"已停止") is None or node(stopped,"Disconnect") is not None:
    raise RuntimeError("Concord did not return to stopped state")
print("Verified local-profile Concord VPN backend acknowledgement, re-entry and stop")
PY
else
  grep -q '内核管理' reentry/core.xml
  grep -q 'Mihomo' reentry/core.xml
  grep -q 'sing-box' reentry/core.xml
  python3 tool/android-singbox/emulator-reentry-vpn.py
fi
