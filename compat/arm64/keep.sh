#!/bin/bash
# keep.sh FOLDER: as one commit on vmm-logs/RUN-arm64 (with -$EACH, where the request has several), beside the other sessions' logs.
set -euo pipefail
cd "$1" && git init -q && git add -A
git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "what the restore images hold"
git push -qf "https://x-access-token:$GITHUB_TOKEN@github.com/$GITHUB_REPOSITORY" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-arm64${EACH:+-$EACH}"
