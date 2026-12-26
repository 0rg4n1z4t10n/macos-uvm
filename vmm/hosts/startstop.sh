#!/bin/bash
# startstop.sh COUNT: start and stop a small VM COUNT times: the firmware alone, no disk,
# no network, no macOS. One line per start, so the last one says how far a lost Mac got.
set -uo pipefail
here=$(cd "$(dirname "$0")/../ci" && pwd)
VMM=$here/../hv/build/uvm-vmm-core
. "$here/stopvmm.sh"
dir=$(mktemp -d "$PWD/starts.XXXX"); cd "$dir" || exit 1
cp "$FW/${FWNAME:-BHYVE}.fd" fw.fd
mkfifo in; sleep 100000 > in & hold=$!
export UVM_VMM_TRACE=0
echo "stop: ${UVM_VMM_STOP:-default}"
for i in $(seq "$1"); do
  "$VMM" -A -H -P -u -w -c "${CPUS:-4}" -m "${MEM:-1G}" -s 0:0,hostbridge -s 31,lpc -l com1,stdio -f bootrom,"$PWD/fw.fd" < in > serial.log 2> err.log &
  pid=$!
  for _ in $(seq 40); do sleep 0.25; [ -s serial.log ] && break; done
  up=$SECONDS
  stopvmm "$VMM" $pid
  echo "$(date -u +%T) start $i: $(wc -c < serial.log | tr -d ' ') bytes of serial, $((SECONDS - up)) s to stop, $(vm_stat | awk '/Pages free/ {print int($3 * 4096 / 1e6)}') MB free$(grep -h "hv_v" err.log | tr "\n" " ")"
done
kill $hold; tail -3 err.log
