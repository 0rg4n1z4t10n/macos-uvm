#!/bin/bash
# boot.sh [DISK...]: boot root.raw with work.dmg, the iOS runtime's disk (as this
# Mac has it mounted, read-only) and more disks; set the VM up. Run in $OUT.
T=$(cd "$(dirname "$0")" && pwd); vmsh() { "$VMM/ci/vmsh.py" "$@"; }
mounted() { mount | awk '/Volumes\/iOS_22F77/ {print $1}'; }
[ -n "${NORUNTIME:-}" ] || [ -n "$(mounted)" ] || xcrun simctl runtime list > /dev/null
[ -n "${NORUNTIME:-}" ] || for _ in $(seq 60); do [ -n "$(mounted)" ] && break; sleep 2; done
[ -n "${NORUNTIME:-}" ] || r=$(diskutil info "$(mounted)" | awk '/APFS Physical Store:/ {print $NF}' | sed 's/s[0-9]*$//')
echo "runtime disk: ${r:-none}"
"$T/vm.sh" start "$PWD/root.raw" "$PWD/work.dmg" ${r:+"/dev/r$r,ro"} "$@" && "$T/vm.sh" wait 420 || exit 1
grep -v "vmx_set\|fbuf\|vcpu" vm/vmm.err | head -5
vmsh -t 120 "sw_vers -productVersion; sysctl hw.memsize; ${SETUP:-/usr/local/uvm/setup.sh}"
