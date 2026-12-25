#!/bin/bash
# run-job.sh [JITCONFIG_FILE]: run one GitHub Actions job with the runner on
# this disk, then return its exit status. The one-time config is read and
# deleted before the runner starts, so it is never left on the disk. The runner writes into its own
# folder; on a read-only layer it runs from a copy.
set -u
. "$(cd "$(dirname "$0")" && pwd)/runner-env.sh"
cfg=${1:-$L/jitconfig}
[ -s "$cfg" ] || { echo "run-job: no runner config at $cfg" >&2; exit 2; }
jit=$(cat "$cfg"); rm -f "$cfg"
case "$jit" in *[!A-Za-z0-9+/=]*) echo "run-job: runner config is not base64" >&2; exit 2 ;; esac
r=$L/${RUNNER_DIR:-actions-runner}
if ! touch "$r/.writable" 2> /dev/null; then
  w=${UVM_RUNNER_COPY:-/private/var/tmp/actions-runner}
  [ -d "$w" ] || ditto "$r" "$w" || exit 2
  r=$w
fi
rm -f "$r/.writable"
cd "$r" && exec ./run.sh --jitconfig "$jit"
