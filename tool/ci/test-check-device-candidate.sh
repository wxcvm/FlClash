#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GITHUB_REPOSITORY=wxcvm/FlClash
cat > "$tmp/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
sha=4e46582ba979fac5d068bdbb9223f3617fc4ed83
case "$*" in
  'api repos/wxcvm/FlClash/actions/runs/46171677782')
    jq -n --arg sha "$sha" --arg scenario "$SCENARIO" '
      {head_sha: (if $scenario == "wrong-sha" then "other" else $sha end),
       head_repository: {full_name: (if $scenario == "fork" then "other/FlClash" else "wxcvm/FlClash" end)},
       repository: {full_name:"wxcvm/FlClash"}, path:".github/workflows/build.yaml",
       event:"pull_request", status:(if $scenario == "running" then "in_progress" else "completed" end),
       conclusion:"success", pull_requests:[{number:213,head:{sha:$sha},base:{ref:"main"}}]}'
    ;;
  'api repos/wxcvm/FlClash/actions/runs/46171677782/jobs?filter=latest&per_page=100')
    jq -n --arg scenario "$SCENARIO" '
      {total_count:(if $scenario == "truncated" then 11 else 10 end),jobs:(["CI scope","Dart","Plugins","Desktop linux","Desktop windows","Desktop macos","Go core","Android unit tests","Windows helper test","Rust"] |
        map({name:.,status:"completed",conclusion:(if . == "Desktop macos" and $scenario == "cancelled" then "cancelled" elif . == "Dart" and $scenario == "skipped" then "skipped" else "success" end)}))}'
    ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$tmp/gh"
export PATH="$tmp:$PATH"
for SCENARIO in success wrong-sha fork running cancelled skipped truncated; do
  export SCENARIO
  rc=0
  bash "$root/check-device-candidate.sh" > "$tmp/output" 2>&1 || rc=$?
  if [[ "$SCENARIO" == success ]]; then
    test "$rc" = 0
  else
    test "$rc" != 0
  fi
  echo "PASS: $SCENARIO"
done
