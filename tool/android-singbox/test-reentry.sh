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
  echo 'Verified candidate Concord controls; VPN start, active re-entry and stop were not tested'
else
  grep -q '内核管理' reentry/core.xml
  grep -q 'Mihomo' reentry/core.xml
  grep -q 'sing-box' reentry/core.xml
  python3 tool/android-singbox/emulator-reentry-vpn.py
fi
