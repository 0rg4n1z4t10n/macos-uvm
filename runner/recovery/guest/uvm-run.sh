#!/bin/bash
# uvm-run.sh: the entry point of a runner VM, run by `uvm run IMAGE -- /Volumes/actions-runner/uvm-run.sh`
# (or by Recovery's older init from each data volume). Starts the Apple services the runner needs,
# then runs the one job whose config the VM was given. Without a config it does nothing.
here=$(cd "$(dirname "$0")" && pwd)
cfg=""
for f in /Volumes/uvm-runner/jitconfig "/Volumes/My Shared Files/uvm-runner/jitconfig" /private/var/run/uvm-runner/jitconfig "$here/jitconfig"; do
  [ -s "$f" ] && { cfg=$f; break; }
done
[ -n "$cfg" ] || { echo "uvm-run: no runner config; nothing to do"; exit 0; }
echo "uvm-run: runner config found at $cfg"
mkdir -p /private/var/run/uvm-runner && chmod 700 /private/var/run/uvm-runner
cp "$cfg" /private/var/run/uvm-runner/job.jit && chmod 600 /private/var/run/uvm-runner/job.jit
rm -f "$cfg" 2> /dev/null
"$here/services.sh" || echo "uvm-run: some services didn't start; trying the job anyway"
exec "$here/run-job.sh" /private/var/run/uvm-runner/job.jit
