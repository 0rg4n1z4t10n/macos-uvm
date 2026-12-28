#!/bin/bash
# Power off the VM that vm-up.sh started (also when NET=1 ran it as root).
here=$(cd "$(dirname "$0")" && pwd)
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}
core=${VMM_CORE:-$here/../hv/build/uvm-vmm-core}
. "$here/stopvmm.sh"
stage() { [ -d "${OUT:-}/log" ] && echo "$(date -u +%T) $*" >> "$OUT/log/stages.txt"; return 0; }
seen -f "$core" && stage "vm-down: stopping the VMM"
# SIGQUIT: the core suspends the VM and exits; SIGTERM is the guest's power button. Never SIGKILL (see stopvmm.sh).
for sig in QUIT TERM; do
  seen -f "$core" || break
  pkill -$sig -f "$core" 2>/dev/null; sudo -n pkill -$sig -f "$core" 2>/dev/null
  for _ in $(seq 20); do seen -f "$core" || break; sleep 1; done
done
pgrep -fl "$core" && echo "uvm-vmm still running"
stage "vm-down: done"
kill "$(cat "$VMDIR/stdin-holder.pid" 2>/dev/null)" 2>/dev/null
true
