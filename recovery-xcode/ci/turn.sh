#!/bin/bash
# turn.sh: waits until no boot job waits for a Mac and no other resumed stream (runner, uvm tool, edk2) has or wants one.
# turn.sh RUN: while our session in RUN still waits for its Mac, cancels RUN as soon as a boot job waits too.
# After vmm/hostbase/ci/turn.sh. Needs gh with GH_TOKEN (actions: read, or write with RUN) and GITHUB_REPOSITORY.
set -uo pipefail
api=repos/$GITHUB_REPOSITORY/actions mine=${1:-}
boot='zzi2w0|zojnqy|e8u16e' others='b2nk1c|nnsngh|edk2'
runs() { # BRANCHES PATHS
  gh api "$api/runs?per_page=60" --jq ".workflow_runs[] | select(.status != \"completed\" and (.head_branch | test(\"$1\")) and (.path | test(\"$2\"))) | .id"
}
jobs() { gh api "$api/runs/$1/jobs?per_page=60" --jq "$2"; }
booting() {
  local r
  for r in $(runs "$boot" 'vmm.yml|kernel.yml'); do
    # shellcheck disable=SC2016
    jobs "$r" '.jobs as $all | [$all[] | select(.status == "in_progress" and (.name | test("ask")))] | length as $has
      | $all[] | select($has == 0 and .status == "queued" and ((.labels | join(",")) | test("intel"))) | "\(.run_id) \(.name)"'
  done
}
sharing() {
  local r
  for r in $(runs "$others" '.'); do
    jobs "$r" '.jobs[] | select(.status != "completed" and ((.labels | join(",")) | test("macos"))) | "\(.run_id) \(.name)"'
  done
}
if [ -n "$mine" ]; then
  while :; do
    s=$(jobs "$mine" '[.jobs[] | select(.name | test("ask")) | .status] | join(" ")') || { sleep 20; continue; }
    [[ "$s" = *in_progress* || "$s" = *completed* ]] && { echo "our session has its Mac"; exit 0; }
    if [ -n "$s" ]; then w=$(booting); [ -n "$w" ] && { echo "giving way to:"; echo "$w"; gh api -X POST "$api/runs/$mine/cancel"; exit 0; }; fi
    sleep 15
  done
fi
quiet=0
while :; do
  w=$(booting; sharing)
  if [ -z "$w" ]; then quiet=$((quiet + 1)); [ $quiet = 2 ] && { echo "nobody waits"; exit 0; }; else quiet=0; echo "$(date -u +%T) $(head -1 <<< "$w")"; fi
  sleep 20
done
