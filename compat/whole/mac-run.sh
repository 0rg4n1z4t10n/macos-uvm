#!/bin/bash
# mac-run.sh PART: mac-trial.sh PART with its output on the branch vmm-logs/RUN-JOB every 20 s, as the log of a Mac that goes silent is lost.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) log=${RUNNER_TEMP:-/tmp}/trial-$1.txt
"$here/beacon.sh" "$log" & b=$!
"$here/mac-trial.sh" "$1" 2>&1 | tee "$log"; code=${PIPESTATUS[0]}
kill $b; ONCE=1 "$here/beacon.sh" "$log"
exit $code
