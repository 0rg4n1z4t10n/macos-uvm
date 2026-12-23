#!/bin/bash
# Power off the VM that vm-up.sh started.
here=$(cd "$(dirname "$0")" && pwd)
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}
. "$here/stopvmm.sh"
stopvmm "${VMM_CORE:-$here/../hv/build/uvm-vmm-core}" ""
kill "$(cat "$VMDIR/stdin-holder.pid" 2>/dev/null)" 2>/dev/null
true
