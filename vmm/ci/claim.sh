#!/bin/bash
# A workflow asks for a Mac several times, because GitHub hands them out in no
# particular order. The first job to start claims the run; the others see that
# and end within seconds. Writes won=1 or won= to GITHUB_OUTPUT.
# The claim points at the default branch: GitHub refuses a job's token a ref to a
# commit whose workflows are on no branch any more, which happens to a re-run.
# Needs GH_TOKEN with contents: write.
set -uo pipefail
ref=refs/uvm-claims/$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT-$GITHUB_JOB${CLAIM_NAME:+-$CLAIM_NAME}
for try in 1 2 3 4; do
  sha=$(gh api "repos/$GITHUB_REPOSITORY/commits/HEAD" --jq .sha) || continue
  if out=$(gh api -X POST "repos/$GITHUB_REPOSITORY/git/refs" -f ref="$ref" -f sha="$sha" 2>&1); then
    echo "this Mac takes the job"; echo "won=1" >> "$GITHUB_OUTPUT"; exit 0
  fi
  case $out in *"already exists"*)
    echo "another Mac has the job"; echo "won=" >> "$GITHUB_OUTPUT"; exit 0 ;;
  esac
  sleep $((try * 3))
done
echo "can't claim $ref: $out"; exit 1
