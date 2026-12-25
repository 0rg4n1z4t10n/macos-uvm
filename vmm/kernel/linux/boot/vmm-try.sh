#!/bin/bash
# Starts a kernel in our VMM and prints what process 1 found: vmm-try.sh WORKDIR INIT BOOT_ARGS (WHOLE_LOG=1: everything, with times)
# Env: VMM (uvm-vmm-core), RAW=1 (the plain kernel, for 10.15 and older), SMP, MEM, SECS, DONE (what the log must show), and the VMM's own UVM_VMM_*
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
out=$(mktemp -d) DONE=${DONE:-UVM-INIT done}
trap 'rm -r "$out"' EXIT
if [ "${RAW:-0}" = 1 ]; then ln -s "$(realpath "$1/kernel")" "$out/kc"; else "$here/mkcollection.py" "$1/kernel" "$out/kc" 200; fi
UVM_KVM_INTEL=1 UVM_VMM_RAMDISK=$2 timeout "${SECS:-60}" "$VMM" -A -H -P -u -w -c "${SMP:-4}" -m "${MEM:-4096}M" -s 0:0,hostbridge -s 31,lpc \
	-l com1,stdio -f "kcboot,$out/kc,$(cat /proc/sys/kernel/random/uuid),serial=3 rd=md0 $3" </dev/null > >(perl -MTime::HiRes=time -ne 'BEGIN { $| = 1; $s = time } printf "%.3f %s", time - $s, $_' > "$out/log") 2>&1 &
vmm=$!
while kill -0 $vmm 2>/dev/null && ! grep -qaE "$DONE|panic\(" "$out/log" 2>/dev/null; do sleep 0.1; done
sleep 0.3
kill $vmm 2>/dev/null || true
status=0
wait $vmm 2>/dev/null || status=$?
took=$(tr -d '\r' < "$out/log" | sed -nE 's/^([0-9.]+) .*UVM-INIT (child ended|done).*/\1/p' | paste -sd' ')
echo "== ${1##*/}, ${SMP:-4} processors, ${MEM:-4096} MB, low ${UVM_VMM_LOWMEM:-3072}: $3${took:+, seconds to the end of its child and to the end: $took}"
tr -d '\r' < "$out/log" | grep -aE "not zero|delayed init|INIT (Darwin|clock|free|lock|wrong|fillers|touched|pages|vnodes|network|done)|UVM-TEST|ahead: |kcboot: |UVM-KEXT|Unsupported|panic\(" | cut -c1-140
[ -z "${WHOLE_LOG:-}" ] || { echo "== the whole log:"; tr -d '\r' < "$out/log"; }
grep -qaE "$DONE" "$out/log" || { echo "== not done, the VMM ended with $status, the end of the log:"; tr -d '\r' < "$out/log" | tail -n 25; exit 1; }
