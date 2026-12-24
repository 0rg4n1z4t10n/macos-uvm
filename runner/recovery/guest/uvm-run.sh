#!/bin/bash
# uvm-run.sh: started by Recovery's uvm init from each data volume. If a
# one-time runner config was given to this VM, run that one job; init powers
# the VM off afterwards. Without a config it does nothing.
here=$(cd "$(dirname "$0")" && pwd)
for f in /Volumes/uvm-runner/jitconfig "/Volumes/My Shared Files/uvm-runner/jitconfig" /private/var/run/uvm-runner/jitconfig "$here/jitconfig"; do
  if [ -s "$f" ]; then
    echo "uvm-run: runner config found at $f"
    cp "$f" "$here/tmp.jit" && chmod 600 "$here/tmp.jit"
    rm -f "$f" 2>/dev/null
    exec "$here/run-job.sh" "$here/tmp.jit"
  fi
done
echo "uvm-run: no runner config; nothing to do"
