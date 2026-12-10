#!/usr/bin/env bash
# Fail closed: only this reviewed integration commit and its exact PR CI may be used.
set -euo pipefail
repo=wxcvm/FlClash
sha=4e46582ba979fac5d068bdbb9223f3617fc4ed83
run=46171677782
test "${GITHUB_REPOSITORY:?}" = "$repo"
info=$(gh api "repos/$repo/actions/runs/$run")
jq -e --arg sha "$sha" --arg repo "$repo" '
  .head_sha == $sha and .head_repository.full_name == $repo and
  .repository.full_name == $repo and .path == ".github/workflows/build.yaml" and
  .event == "pull_request" and .status == "completed" and .conclusion == "success" and
  any(.pull_requests[]; .number == 213 and .head.sha == $sha and .base.ref == "main")
' <<< "$info" >/dev/null
jobs=$(gh api "repos/$repo/actions/runs/$run/jobs?filter=latest&per_page=100")
jq -e '
  .jobs as $jobs |
  .total_count == ($jobs | length) and
  (["CI scope","Dart","Plugins","Desktop linux","Desktop windows","Desktop macos","Go core","Android unit tests","Windows helper test","Rust"] |
    all(.[]; . as $name | any($jobs[]; .name == $name and .status == "completed" and .conclusion == "success"))) and
  all($jobs[]; .status == "completed" and (.conclusion == "success" or .conclusion == "skipped"))
' <<< "$jobs" >/dev/null
echo "Verified pinned device candidate $sha at CI run $run."
