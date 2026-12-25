#!/bin/bash
# turn.sh: waits until no boot job waits for an Intel Mac and no other stream (Xcode, uvm tool, host base, edk2) has, wants or waits for a Mac.
# turn.sh RUN ROUND: while our session in RUN still waits for its Mac and one of those waits too, starts the
# workflow again as round ROUND+1 and cancels RUN. From round 3 on it keeps its place.
# After recovery-xcode/ci/turn.sh; this stream goes last. Needs gh with GH_TOKEN (actions: read, or write with RUN) and GITHUB_REPOSITORY.
set -uo pipefail
api=repos/$GITHUB_REPOSITORY/actions mine=${1:-} round=${2:-1} edk2=repos/${GITHUB_REPOSITORY%/*}/edk2/actions
boot='zzi2w0|zojnqy|e8u16e' others='uhz9gc|nnsngh|i8co8m|yqp5jv'
get() { local o; o=$(gh api "$1" --jq "$2") && echo "$o"; }
runs() { # BRANCHES PATHS
  get "$api/runs?per_page=60" ".workflow_runs[] | select(.status != \"completed\" and (.head_branch | test(\"$1\")) and (.path | test(\"$2\"))) | .id"
}
jobs() { get "${3:-$api}/runs/$1/jobs?per_page=60" "$2"; }
booting() {
  local r
  for r in $(runs "$boot" 'vmm.yml|kernel.yml'); do
    # shellcheck disable=SC2016
    jobs "$r" '.jobs as $all | [$all[] | select(.status == "in_progress" and (.name | test("ask")))] | length as $has
      | $all[] | select($has == 0 and .status == "queued" and ((.labels | join(",")) | test("intel"))) | "\(.run_id) \(.name)"'
  done
}
sharing() {
  # shellcheck disable=SC2016
  local r mac='.jobs[] | select(.status != "completed" and (((.labels | join(",")) | test("macos")) or (.name | test("our turn")))) | "\(.run_id) \(.name)"'
  for r in $(runs "$others" '.'); do
    jobs "$r" "$mac"
  done
  for r in $(get "$edk2/runs?per_page=30" '.workflow_runs[] | select(.status != "completed") | .id'); do
    jobs "$r" "$mac" "$edk2"
  done
}
if [ -n "$mine" ]; then
  [ "$round" -ge 3 ] && { echo "round $round: keeping our place"; exit 0; }
  while :; do
    s=$(jobs "$mine" '[.jobs[] | select(.name | test("ask")) | .status] | join(" ")') || { sleep 20; continue; }
    [[ "$s" = *in_progress* || "$s" = *completed* ]] && { echo "our session has its Mac"; exit 0; }
    if [ -n "$s" ]; then w=$(booting; sharing); [ -n "$w" ] && { echo "giving way to:"; echo "$w"
      gh api -X POST "$api/workflows/runner-recovery.yml/dispatches" -f ref="$GITHUB_REF_NAME" -f "inputs[round]=$((round + 1))" && echo "round $((round + 1)) started"
      gh api -X POST "$api/runs/$mine/cancel"; exit 0; }; fi
    sleep 15
  done
fi
quiet=0
while :; do
  w=$(booting; sharing)
  if [ -z "$w" ]; then quiet=$((quiet + 1)); [ $quiet = 2 ] && { echo "nobody waits"; exit 0; }; else quiet=0; echo "$(date -u +%T) $(head -1 <<< "$w")"; fi
  sleep 20
done
