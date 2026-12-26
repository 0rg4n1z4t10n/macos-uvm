#!/bin/bash
# The Linux guest's and the load's own checks, for guests that share one kept VM (vmm/hv/keep): keep-devices.sh [-o FOLDER]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=; [ "${1:-}" = -o ] && out=$2; out=${out:-$(mktemp -d)}; mkdir -p "$out"
export UVM_VMM_KEEP=devices UVM_VMM_KEEP_CHECK=1 UVM_VMM_KEEP_IDLE=120
failed=0
part() { # NAME SECONDS COMMAND...
  local name=$1 limit=$2 rc=0; shift 2
  "$@" > "$out/$name.txt" 2>&1 & local pid=$!
  for ((i = 0; i < limit; i++)); do kill -0 $pid 2> /dev/null || break; sleep 1; done
  if kill -0 $pid 2> /dev/null; then
    echo "$name isn't done after $limit s:"; ps axo pid,ppid,stat,wchan:25,etime,args | grep -v "\[" | tail -40 | cut -c1-200
    for p in $(pgrep "uvm-keeper|uvm-vmm-core"); do echo "threads of $p"; for t in /proc/$p/task/*; do echo "$(cat $t/comm) $(sudo -n cat $t/stack 2> /dev/null | head -4 | tr '\n' ' ')"; done; done
    pkill -9 uvm-vmm-core; kill $pid; pkill -9 -f linuxguest.sh; pkill -9 -f load.py
  fi
  wait $pid || { rc=$?; failed=1; }
  echo "== $name: status $rc after $i s, $(grep -aE '^DONE|good' "$out/$name.txt" | tail -1)"
  [ $rc = 0 ] || { grep -a "^FAIL\|problem\|failed" "$out/$name.txt" | head -20; tail -40 "$out/$name.txt" | cut -c1-300; }
}
part linux1 200 "$here/linuxguest.sh" -b uvm -c 2 -m 2048 -t 150 -n uvmtap0 -o "$out/linux1"
part starts 200 "$here/load.py" -n 30 -j 1 -c 2 -m 1024 -t 60 -T uvmload -o "$out/starts" starts
part stop 150 "$here/load.py" -n 12 -j 1 -c 2 -m 1024 -o "$out/stop" stop
part linux2 200 "$here/linuxguest.sh" -b uvm -c 2 -m 2048 -t 150 -n uvmtap0 -o "$out/linux2"
log=$(ls -t /tmp/uvm-keeper-"$(id -u)"/*.log | head -1)
echo "keepers: $(pgrep -c uvm-keeper), guests of the last one: $(grep -c 'ended with' "$log")"
grep -h "still open\|didn't end" /tmp/uvm-keeper-"$(id -u)"/*.log | sort | uniq -c | head -20 && failed=1
exit $failed
