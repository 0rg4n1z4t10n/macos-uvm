#!/bin/bash
# boot.sh: boot root.raw with work.dmg, xcode.dmg and the iOS runtime's disk
# (runtime.raw if it exists, else this Mac's own, read-only). Run in $OUT.
T=$(cd "$(dirname "$0")" && pwd)
[ -f runtime.raw ] && r=$PWD/runtime.raw || r=$("$T/runtimedisk.sh")
echo "runtime disk: $r"
"$T/vm.sh" start "$PWD/root.raw" "$PWD/work.dmg" "$r,ro" "$PWD/xcode.dmg" && "$T/vm.sh" wait 420 || exit 1
grep -a "UVM-INIT" vm/serial.log
"$VMM/ci/vmsh.py" -t 120 "sw_vers -productVersion; sysctl hw.memsize; ${SETUP:-/usr/local/uvm/setup.sh}"
