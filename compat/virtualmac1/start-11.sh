#!/bin/bash
# start-11.sh HELPERS [CPUS]: starts macOS 11.3's own VM kernel in three stages and keeps the log of each beside UVM_CACHE's files.
# HELPERS is the folder with uvm-boot-test. UVM_CACHE is the folder that fetch-11 filled, nothing else's.
# Passed: stage 1 the kernel's first line on the serial port, stage 2 its start disk, stage 3 our agent's first answer. One VM at a time, no network, no disk of the Mac.
set -uo pipefail
tool=${1:?the folder with uvm-boot-test}/uvm-boot-test cpus=${2:-1}
: "${UVM_CACHE:?the folder that fetch-11 filled}"
grep -q 'version 11.3 ' "$UVM_CACHE/complete.txt" || { echo "UVM_CACHE doesn't hold macOS 11.3"; exit 1; }
logs=$UVM_CACHE/logs; mkdir -p "$logs"
run() { local n=$1; shift; "$tool" boot --cpus "$cpus" --memory 4096 --args "vm_compression_limit=131072" "$@" > "$logs/$n.txt" 2>&1; echo "$n: status $?, $(wc -c < "$logs/$n.txt" | tr -d ' ') bytes in $logs/$n.txt"; }
end() { echo "FAILED at stage $1. The end of the log:"; tail -40 "$logs/$2.txt" | cut -c1-300; exit "$1"; }
run serial --log --seconds 30 --after-ms 3000
grep -aq 'Darwin Kernel Version 20\.4\.0' "$logs/serial.txt" || end 1 serial
echo "PASSED 1, the kernel speaks: $(grep -a -m1 'Darwin Kernel Version 20' "$logs/serial.txt" | cut -c1-160)"
grep -aqE 'BSD root: md0' "$logs/serial.txt" || end 2 serial
echo "PASSED 2, the start disk: $(grep -a -m1 'BSD root' "$logs/serial.txt" | cut -c1-160)"
run agent --command --seconds 30
grep -aq '^stage first_command ' "$logs/agent.txt" || end 3 agent
echo "PASSED 3, our agent answers: $(grep -a '^stage ' "$logs/agent.txt" | tail -3 | tr '\n' ';')"
