#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
repo=${1:?supply readable FlClash Git checkout}
serial=${2:?supply isolated emulator serial}
source=2d1ffb72584570e0f8a3cd4392eea04af3814ef8
path=android/service/src/main/java/com/follow/clash/service/VpnAccessPackages.kt
helper=proof/src/main/java/com/follow/clash/service/VpnAccessPackages.kt
git -C "$repo" show "$source:$path" >"$helper"
test "$(git hash-object "$helper")" = 7f14b925a565725b7130cda49c8392de9abadcf8
[[ "$serial" =~ ^emulator-[0-9]+$ ]]
a=(adb -s "$serial")
test "$("${a[@]}" shell getprop ro.kernel.qemu | tr -d '\r')" = 1
gradle --no-daemon :proof:assembleDebug :dummy:assembleDebug
"${a[@]}" install proof/build/outputs/apk/debug/proof-debug.apk
"${a[@]}" install dummy/build/outputs/apk/debug/dummy-debug.apk
check_phase() {
   out=$("${a[@]}" shell am instrument -w -e phase "$1" test.fic.builderproof/com.follow.clash.service.BuilderProof)
   printf '%s\n' "$out"
   grep -Fqx "INSTRUMENTATION_RESULT: proof=FIC_BUILDER_DIAGNOSTICS_COMPLETE:$1" <<<"$(tr -d '\r' <<<"$out")"
   grep -Fqx "INSTRUMENTATION_CODE: -1" <<<"$(tr -d '\r' <<<"$out")"
}
check_phase installed
"${a[@]}" uninstall test.fic.builderdummy
! "${a[@]}" shell pm list packages test.fic.builderdummy | grep -Fq package:test.fic.builderdummy
check_phase stale
