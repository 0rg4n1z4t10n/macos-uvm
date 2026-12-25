#!/bin/bash
# run-job.sh [JITCONFIG_FILE]: run one GitHub Actions job with the runner on
# this disk, then return its exit status. The one-time config is read and
# deleted before the runner starts, so it is never left on the disk.
set -u
. "$(cd "$(dirname "$0")" && pwd)/runner-env.sh"
cfg=${1:-$L/jitconfig}
[ -s "$cfg" ] || { echo "run-job: no runner config at $cfg" >&2; exit 2; }
jit=$(cat "$cfg"); rm -f "$cfg"
case "$jit" in *[!A-Za-z0-9+/=]*) echo "run-job: runner config is not base64" >&2; exit 2 ;; esac
cd "$L/${RUNNER_DIR:-actions-runner}" && exec ./run.sh --jitconfig "$jit"
