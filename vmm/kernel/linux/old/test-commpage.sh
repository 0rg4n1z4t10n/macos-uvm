#!/bin/bash
# The commpage's first write (UVM_VMM_COMMPAGE, vmm/hv/src/lib/firmware/kcboot.c): the kernel panics when time runs out between the page's address and that write.
# Usage: VMM=uvm-vmm-core test-commpage.sh WORKDIR [ROUNDS]    WORKDIR holds kernel and init. Env: RAW=1 for a kernel up to 10.15, CROWD (starts at once)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) work=$(cd "$1" && pwd -P) rounds=${2:-10} crowd=${CROWD:-32} failed=0
# In a crowd the processors' lines mix, and process 1's can still be on their way when it restarts the VM, which ends the VMM with 2.
ran="UVM-INIT|the VMM ended with 2," panic="panic\(cpu|Kernel trap|System uptime in nanoseconds"
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT
export SECS=60 MEM=2048 UVM_VMM_CPU_MODEL=${UVM_VMM_CPU_MODEL:-306a9}
one() { "$here/../boot/vmm-try.sh" "$work" "$work/init" "debug=8" > "$1" 2>&1; }
# count NAME WANTED-STARTS LOG...
count() {
	local name=$1 wanted=$2 good panics neither
	shift 2
	panics=$(grep -laE "$panic" "$@" | wc -l) good=$(grep -LaE "$panic" "$@" | xargs -r grep -laE "$ran" | wc -l)
	echo "$name: $good of $# started, $panics panicked"
	[ "$wanted" = any ] || [ "$good" = "$wanted" ] || { failed=1; echo "FAIL  wanted $wanted"; }
	neither=$(grep -LaE "$ran|$panic" "$@" | head -3)
	[ -z "$neither" ] || tail -n 8 $neither | cut -c1-200
}

for smp in 1 4; do
	for on in 0 1; do
		for ((i = 0; i < rounds; i++)); do SMP=$smp UVM_VMM_COMMPAGE=$on UVM_VMM_COMMPAGE_TEST=30 one "$out/held$smp$on-$i"; done
		count "held for 30 ms, $smp processors, UVM_VMM_COMMPAGE=$on" $((on * rounds)) "$out/held$smp$on-"*
	done
done
grep -ahoE "panic\(cpu .{0,90}" "$out"/held10-0 | head -1

for ((i = 0; i < rounds; i++)); do UVM_VMM_COMMPAGE_TEST=0 one "$out/width-$i"; done
echo "how long the first writes take, us (32-bit page):"
grep -ahoE "first writes took [0-9.]+" "$out"/width-* | awk '{ print $4 }' | sort -n | paste -sd' '

for on in 0 1; do
	for ((round = 0; round < 6; round++)); do
		for ((i = 0; i < crowd; i++)); do UVM_VMM_COMMPAGE=$on one "$out/crowd$on-$round-$i" & done
		wait
	done
	count "$crowd at once, not held, UVM_VMM_COMMPAGE=$on" "$([ $on = 1 ] && echo $((6 * crowd)) || echo any)" "$out/crowd$on-"*
done
exit $failed
