#!/bin/bash
# turn.sh STREAM: waits on Linux until STREAM may ask GitHub for a Mac, so that the streams get Macs in the order below.
# GitHub runs five Mac jobs of ours at once. LINE sessions may run or wait at GitHub, which takes some ten minutes to find
# a Mac; the others wait here, the first stream in ORDER first. One that has waited AGE minutes goes ahead of all that
# haven't, so nobody waits forever. It never ends a run: a session started again after a lost Mac, or one that has waited
# LIMIT minutes, just goes on. Called by .github/workflows/mac-turn.yml, whose job is named "Mac turn STREAM".
# Needs gh with GH_TOKEN (actions: read), GITHUB_REPOSITORY and GITHUB_RUN_ID.
set -uo pipefail
ORDER=${ORDER:-uvm arm64 checks hostbase versions ports runner vmm channel xcode tools memory}
LINE=${LINE:-7} AGE=${AGE:-30} LIMIT=${LIMIT:-300} STEP=${STEP:-60}
stream=$1 api=repos/$GITHUB_REPOSITORY/actions
[[ " $ORDER " = *" $stream "* ]] || { echo "no stream $stream in: $ORDER"; exit 64; }
[ "${GITHUB_RUN_ATTEMPT:-1}" -gt 1 ] && { echo "started again: keeps its place"; exit 0; }
[ -f "$(dirname "$0")/turn.jq" ] || { echo "no turn.jq"; exit 1; }

# The unfinished runs with jobs of their own, as one JSON list of jobs.
jobs() {
  local s r runs="" all=""
  for s in in_progress queued; do
    r=$(gh api "$api/runs?status=$s&per_page=100" --jq '.workflow_runs[] | select(.path | test("linux|watch|bins|pages") | not) | .id') || return
    runs+=" $r"
  done
  for r in $(tr ' ' '\n' <<< "$runs" | sort -u); do
    all+=$(gh api "$api/runs/$r/jobs?per_page=100" --jq '.jobs') || return
  done
  jq -cs 'add // []' <<< "$all"
}

while [ $((SECONDS / 60)) -lt "$LIMIT" ]; do
  if all=$(jobs) && now=$(jq -r --arg order "$ORDER" --arg run "$GITHUB_RUN_ID" --arg stream "$stream" --argjson line_max "$LINE" --argjson age "$AGE" \
      -f "$(dirname "$0")/turn.jq" <<< "$all"); then
    echo "$(date -u +%T) $now"
    [[ "$now" = go* ]] && exit 0
  fi
  sleep $((STEP + RANDOM % (STEP / 4 + 1)))
done
echo "waited $LIMIT minutes: goes on"
