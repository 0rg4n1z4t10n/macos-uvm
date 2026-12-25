#!/bin/bash
# The guest's services tested on Linux, before a Mac sees them: test-linux.sh [plain|address|thread|services]
# address and thread build the agent with that sanitizer and run its tests only; services is
# the network's and the name service's tests the disk builder's and the service layers'.
set -euo pipefail
cd "$(dirname "$0")"; kind=${1:-plain}
if [ "$kind" = services ]; then
  make -s -C ../hostbase build/hostfs; pids=(); (python3 test_net.py) & pids+=($!); (python3 test_dns.py) & pids+=($!); (python3 ../recovery/test_service_layer.py) & pids+=($!); (cd ../hostbase; python3 test_hostfs.py build/hostfs) & pids+=($!)
  bad=0; for p in "${pids[@]}"; do wait "$p" || bad=1; done; exit $bad
fi
rm -f build/agent-linux
case $kind in plain) make -s build/agent-linux;; *) make -s build/agent-linux CFLAGS="-O1 -g -std=gnu11 -fsanitize=$kind,undefined -fno-sanitize-recover=undefined";; esac
export TSAN_OPTIONS=halt_on_error=1 ASAN_OPTIONS=detect_leaks=1
small=(); [ "$kind" = plain ] || { small=(--file 200 --fuzz 500 --bulk 50); export AGENT_MB=300; }
python3 test_agent.py "build/agent-linux agent" ${small[@]+"${small[@]}"}
[ "$kind" = plain ] || exit 0

# The host's client with the agent itself: long output, many at once, a large copy, and a client that dies in the middle.
d=$(mktemp -d); trap 'kill $agent 2> /dev/null; rm -rf "$d"' EXIT
build/agent-linux agent --no-vsock --unix "$d/s" & agent=$!
ctl() { python3 ../ci/uvmctl.py --unix "$d/s" "$@"; }
until [ -S "$d/s" ]; do sleep 0.05; done
[ "$(ctl exec -- head -c 200000000 /dev/zero | wc -c)" = 200000000 ]; echo "ok   client: 200 MB of output"
pids=(); for i in $(seq 40); do ctl exec -- /bin/sh -c "echo $i; exit $i" > "$d/out.$i" & pids+=($!); done
for i in $(seq 40); do st=0; wait "${pids[i - 1]}" || st=$?; [ "$st $(cat "$d/out.$i")" = "$i $i" ]; done; echo "ok   client: 40 commands at once"
head -c 500000000 /dev/urandom > "$d/big"; ctl put "$d/big" "$d/there"; ctl get "$d/there" "$d/back"; cmp "$d/big" "$d/back"; echo "ok   client: 500 MB there and back"
long=4711.$RANDOM; before=$(ls "$d" | wc -l); python3 ../ci/uvmctl.py --unix "$d/s" put "$d/big" "$d/cut" & c=$!; until ls "$d" | grep -q cut; do sleep 0.01; done; kill -9 $c; wait $c 2> /dev/null || true
python3 ../ci/uvmctl.py --unix "$d/s" exec -- sleep $long & c=$!; until pgrep -xf "sleep $long" > /dev/null; do sleep 0.05; done; kill -9 $c; wait $c 2> /dev/null || true; sleep 1
[ -z "$(pgrep -xf "sleep $long")" ]; [ ! -e "$d/cut" ]; [ "$(ls "$d" | wc -l)" = "$before" ]; [ "$(ctl exec -- echo still here)" = "still here" ]; echo "ok   client: killed in a copy and in a command"
