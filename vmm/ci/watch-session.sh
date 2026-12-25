#!/bin/bash
# watch-session.sh RUN NAME: runs on Linux beside a Mac session of run RUN whose
# logs go to vmm-logs/RUN-NAME. A session pushes every few seconds; the longest pause of a
# healthy one was 89 s among 5,867 (docs/what-runs-where.md). When its
# Mac has been silent for SILENT seconds, this ends the run and starts it again,
# at most RETRIES times; live.sh then goes on where the lost Mac stopped.
# GitHub itself takes about 45 minutes to notice. A run that GitHub gave up on before
# any Mac was free is started again too. STEPS is a pattern for the names
# of the steps that push logs; RERUN=rerun-failed-jobs keeps the jobs that were done.
# Needs gh with GH_TOKEN (actions: write) and GITHUB_REPOSITORY.
set -uo pipefail
run=$1 branch=refs/heads/vmm-logs/$1-$2
SILENT=${SILENT:-120} RETRIES=${RETRIES:-5} STEP=${STEP:-20} STEPS=${STEPS:-^Scripts from} RERUN=${RERUN:-rerun}
api=repos/$GITHUB_REPOSITORY/actions/runs/$run
url=${LOG_URL:-https://github.com/$GITHUB_REPOSITORY}
say() { echo "$(date -u +%T) $*"; }
tip() { timeout 30 git ls-remote "$url" "$branch" | cut -f1; }

# started, if a Mac of the current attempt has claimed the session
claimed() {
  gh api "$api/jobs?per_page=100" --jq '.jobs[] | select(.status == "in_progress") | .steps[] | select(.status == "in_progress") | .name' > "$steps" || return
  grep -cE "$STEPS" "$steps"; true
}

# whether jobs ended without ever getting a machine, and no session ran
nomac() {
  gh api "$api/jobs?per_page=100" --jq '.jobs[] | if .conclusion == "cancelled" and (.steps | length) == 0 then "(no machine)" else .steps[] | select(.conclusion != "skipped") | .name end' > "$steps" || return
  grep -qxF "(no machine)" "$steps" && ! grep -qE "$STEPS" "$steps"
}
again() {
  [ "$lost" -le "$RETRIES" ] || { say "that was the last try"; exit 1; }
  gh api -X POST "$api/$RERUN" > /dev/null || { say "can't start run $run again"; exit 1; }
  say "run $run starts again"
  last="" since=$SECONDS
  sleep "$STEP"
}

steps=$(mktemp)
last="" since=$SECONDS lost=0
while :; do
  sleep "$STEP"
  state=$(gh api "$api" --jq '.status + " " + (.conclusion // "")') || continue
  case $state in
    "completed failure") nomac || { say "run $run ended: failure"; exit 0; }
      lost=$((lost + 1)); say "GitHub found no Mac for run $run"; again; continue ;;
    completed*) say "run $run ended: ${state#completed }"; exit 0 ;;
  esac
  n=$(claimed) || continue
  [ "$n" -gt 0 ] || { since=$SECONDS; continue; }
  now=$(tip) || continue
  [ "$now" != "$last" ] && { last=$now since=$SECONDS; continue; }
  [ $((SECONDS - since)) -ge "$SILENT" ] || continue
  lost=$((lost + 1))
  say "no sign of life for $((SECONDS - since)) s: Mac $lost lost"
  gh api -X POST "$api/force-cancel" > /dev/null || say "force-cancel refused"
  for _ in $(seq 30); do
    [ "$(gh api "$api" --jq .status)" = completed ] && break
    sleep "$STEP"
  done
  again
done
