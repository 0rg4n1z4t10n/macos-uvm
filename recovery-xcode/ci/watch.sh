#!/bin/bash
# watch.sh RUN NAME: vmm/ci/watch-session.sh, and when RUN gave way to a boot job before it had a Mac (turn.sh
# cancels it then), the run starts again and waits for its next turn. To end a session for good, cancel this watch too.
# Needs gh with GH_TOKEN (actions: write) and GITHUB_REPOSITORY.
set -uo pipefail
api=repos/$GITHUB_REPOSITORY/actions/runs/$1
while :; do
  vmm/ci/watch-session.sh "$1" "$2" || exit
  [ "$(gh api "$api" --jq .conclusion)" = cancelled ] || exit 0
  asked=$(gh api "$api/jobs?per_page=60" --jq '[.jobs[] | select(.name | test("[(]ask"))] | "\(length) \(map(select(.steps | length > 0)) | length)"')
  [ "${asked#* }" = 0 ] && [ "$asked" != "0 0" ] || exit 0
  sleep 20
  gh api -X POST "$api/rerun" > /dev/null || exit 1
  echo "$(date -u +%T) gave way; run $1 waits for its turn again"
  sleep 60
done
