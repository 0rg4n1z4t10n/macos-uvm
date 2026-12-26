#!/bin/bash
# The Linux guest's and the load's own checks, for guests that share one kept VM (vmm/hv/keep): keep-devices.sh [-o FOLDER]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=; [ "${1:-}" = -o ] && out=$2; out=${out:-$(mktemp -d)}; mkdir -p "$out"
export UVM_VMM_KEEP=devices UVM_VMM_KEEP_CHECK=1 UVM_VMM_KEEP_IDLE=120
failed=0
part() { local name=$1 rc=0; shift; "$@" > "$out/$name.txt" 2>&1 || { rc=$?; failed=1; }; echo "== $name: status $rc, $(grep -aE '^DONE|starts good|stops good|good' "$out/$name.txt" | tail -1)"; [ $rc = 0 ] || { grep -a "^FAIL\|problem\|failed" "$out/$name.txt" | head -20; tail -15 "$out/$name.txt" | cut -c1-300; }; }
part linux1 "$here/linuxguest.sh" -b uvm -c 2 -m 2048 -t 150 -n uvmtap0 -o "$out/linux1"
part starts "$here/load.py" -n 30 -j 1 -c 2 -m 1024 -t 60 -T uvmload -o "$out/starts" starts
part stop "$here/load.py" -n 12 -j 1 -c 2 -m 1024 -o "$out/stop" stop
part linux2 "$here/linuxguest.sh" -b uvm -c 2 -m 2048 -t 150 -n uvmtap0 -o "$out/linux2"
log=$(ls -t /tmp/uvm-keeper-"$(id -u)"/*.log | head -1)
echo "keepers: $(pgrep -c uvm-keeper), guests of the last one: $(grep -c 'ended with' "$log")"
grep -h "still open\|didn't end" /tmp/uvm-keeper-"$(id -u)"/*.log | sort | uniq -c | head -20 && failed=1
exit $failed
