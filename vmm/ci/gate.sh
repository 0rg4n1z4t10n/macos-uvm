#!/bin/bash
# gate.sh RUN...: waits until each run, or a newer run of its workflow on its branch, has no Mac job left waiting for a runner
# (its Macs started or it ended), so that sessions behind the gate don't take a place in the line ahead of it. Needs GH_TOKEN.
set -uo pipefail
repo=$GITHUB_REPOSITORY
newest() {
  local wf branch
  read -r wf branch < <(gh api "repos/$repo/actions/runs/$1" --jq '"\(.workflow_id) \(.head_branch)"')
  gh api "repos/$repo/actions/workflows/$wf/runs?branch=$branch&per_page=10" --jq "[.workflow_runs[] | select(.id >= $1)] | max_by(.id) | .id"
}
for _ in $(seq 1000); do
  left=0
  for first in "$@"; do
    run=$(newest "$first") || { left=1; continue; }
    status=$(gh api "repos/$repo/actions/runs/$run" --jq .status) || { left=1; continue; }
    waiting=$(gh api "repos/$repo/actions/runs/$run/jobs?per_page=100" --jq '[.jobs[] | select(.status == "queued" and (.labels | map(startswith("macos")) | any))] | length') || { left=1; continue; }
    echo "$(date -u +%H:%M:%S) run $run ($first): $status, $waiting Mac jobs waiting"
    [ "$status" = completed ] || [ "$waiting" = 0 ] || left=1
  done
  [ "$left" = 0 ] && { echo "the gate opens"; exit 0; }
  sleep 30
done
echo "the gate stayed shut"; exit 1
