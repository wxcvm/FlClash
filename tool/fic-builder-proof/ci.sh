#!/usr/bin/env bash
set -euo pipefail
mapfile -t emulator < <(adb devices | awk '$1 ~ /^emulator-[0-9]+$/ && $2 == "device" {print $1}')
test "${#emulator[@]}" -eq 1
bash tool/fic-builder-proof/run.sh "${GITHUB_WORKSPACE:?}" "${emulator[0]}" 2>&1 | tee builder-runtime.log
