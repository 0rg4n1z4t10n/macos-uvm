#!/bin/bash
# A workflow asks for a Mac several times, because GitHub hands them out in no
# particular order. The first job to start claims the run; the others see that
# and end within seconds. Writes won=1 or won= to GITHUB_OUTPUT.
# Needs GH_TOKEN with contents: write.
set -uo pipefail
ref=refs/uvm-claims/$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT-$GITHUB_JOB
# A commit of its own: GitHub refuses a ref to $GITHUB_SHA once no branch has that commit's workflow files any more.
own() {
  local tree; tree=$(gh api -X POST "repos/$GITHUB_REPOSITORY/git/trees" -f 'tree[][path]=claim' -f 'tree[][mode]=100644' \
    -f 'tree[][type]=blob' -f "tree[][content]=$RUNNER_NAME" --jq .sha) &&
  gh api -X POST "repos/$GITHUB_REPOSITORY/git/commits" -f message="$ref" -f tree="$tree" --jq .sha
}
for try in 1 2 3 4; do
  if out=$(gh api -X POST "repos/$GITHUB_REPOSITORY/git/refs" -f ref="$ref" -f sha="$(own || echo "$GITHUB_SHA")" 2>&1); then
    echo "this Mac takes the job"; echo "won=1" >> "$GITHUB_OUTPUT"; exit 0
  fi
  case $out in *"already exists"*)
    echo "another Mac has the job"; echo "won=" >> "$GITHUB_OUTPUT"; exit 0 ;;
  esac
  sleep $((try * 3))
done
echo "can't claim $ref: $out"; exit 1
