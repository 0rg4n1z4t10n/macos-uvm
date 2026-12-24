#!/bin/bash
# Lets every other thread's jobs have the Intel Macs first (boot, edk2, Xcode, the runner, the uvm tool). turn.sh: waits until none of them waits for one.
# turn.sh RUN: while our session in RUN still waits for its Mac, cancels RUN as soon as one of another thread's waits too.
# Needs gh with GH_TOKEN (actions: read, or write with RUN) and GITHUB_REPOSITORY.
set -uo pipefail
api=repos/$GITHUB_REPOSITORY/actions mine=${1:-}
waiting() {
  local r
  for r in $(gh api "$api/runs?per_page=100" --jq '.workflow_runs[] | select(.status != "completed" and (.head_branch | startswith("claude/host-base") | not)) | .id'); do
    gh api "$api/runs/$r/jobs?per_page=60" --jq '.jobs as $all | [$all[] | select(.status == "in_progress" and (.name | test("ask")))] | length as $has
      | $all[] | select($has == 0 and .status == "queued" and ((.labels | join(",")) | test("intel"))) | "\(.run_id) \(.name)"'
  done
}
if [ -n "$mine" ]; then
  while :; do
    s=$(gh api "$api/runs/$mine/jobs?per_page=60" --jq '[.jobs[] | select(.name | test("ask")) | .status] | join(" ")') || { sleep 20; continue; }
    [[ "$s" = *in_progress* || "$s" = *completed* ]] && { echo "our session has its Mac"; exit 0; }
    if [ -n "$s" ]; then w=$(waiting); [ -n "$w" ] && { echo "giving way to:"; echo "$w"; gh api -X POST "$api/runs/$mine/cancel"; exit 0; }; fi
    sleep 15
  done
fi
quiet=0
while :; do
  w=$(waiting)
  if [ -z "$w" ]; then quiet=$((quiet + 1)); [ $quiet = 2 ] && { echo "nobody waits"; exit 0; }; else quiet=0; echo "$(date -u +%T) $(head -1 <<< "$w")"; fi
  sleep 20
done
