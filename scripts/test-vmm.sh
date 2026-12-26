#!/bin/bash
# End-to-end test of the installed PKG's Intel VMM on an Intel Mac: imports a
# recoveryOS disk as an amd64 image, checks that uvm explains what the vmm
# backend can't do yet, boots it detached and waits for the macOS kernel and
# launchd on the console, then stops and removes it.
# Needs OSXKVM (for get-basesystem.sh's download fallback) and sudo.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
WORK=${WORK:-$PWD/vmm-test}; mkdir -p "$WORK"; cd "$WORK"
SECS=${SECS:-180}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }

uvm --version
uvm backends
"$here/vmm/ci/get-basesystem.sh"
rm -rf bundle && mkdir bundle && mv BaseSystem.cdr bundle/disk.img
cat > bundle/config.json <<JSON
{"arch": "amd64", "cpuCount": 4, "memorySize": 4294967296, "agent": false, "defaultUser": "root",
 "display": {"width": 1280, "height": 800, "pixelsPerInch": 72}}
JSON
uvm rmi local/recovery >/dev/null 2>&1
uvm import bundle local/recovery
uvm images

out=$(uvm run --backend vmm local/recovery -- /usr/bin/true 2>&1); st=$?
echo "$out"
check "run COMMAND on vmm is refused with exit 2" '[ $st = 2 ] && grep -q "guest agent" <<< "$out"'
out=$(uvm run --backend vmm -v /tmp:x local/recovery 2>&1); st=$?
echo "$out"
check "--volume on vmm is refused" '[ $st = 2 ] && grep -q "share host folders" <<< "$out"'
out=$(uvm run --backend vmm --recovery local/recovery 2>&1); st=$?
echo "$out"
check "--recovery on vmm is refused" '[ $st = 2 ] && grep -q "Recovery" <<< "$out"'

t0=$(date +%s)
name=$(uvm run -d --name vmmtest local/recovery); st=$?
check "uvm run -d picks a backend and starts" '[ $st = 0 ] && [ "$name" = vmmtest ]'
uvm ls
kernel="" launchd=""
for i in $(seq "$SECS"); do
  sleep 1
  log=$(uvm logs vmmtest 2>/dev/null)
  [ -z "$kernel" ] && grep -q "Darwin Kernel Version" <<< "$log" && kernel=$(( $(date +%s) - t0 )) && echo "kernel banner after ${kernel} s"
  [ -z "$launchd" ] && grep -q "launchd" <<< "$log" && launchd=$(( $(date +%s) - t0 )) && echo "launchd after ${launchd} s"
  [ -n "$launchd" ] && break
  uvm ls | grep -q "vmmtest.*running" || { echo "instance stopped at ${i} s"; break; }
done
check "macOS kernel starts" '[ -n "$kernel" ]'
check "launchd starts" '[ -n "$launchd" ]'
out=$(uvm exec vmmtest -- /usr/bin/true 2>&1); st=$?
echo "$out"
check "exec on vmm is refused with a clear message" '[ $st = 2 ] && grep -q "vmm backend" <<< "$out"'
echo "-- last console lines"
uvm logs --console vmmtest | tail -8
uvm stop --timeout 20 vmmtest; st=$?
check "uvm stop" '[ $st = 0 ]'
uvm ls
uvm rm vmmtest
check "instance removed" '! uvm ls | grep -q vmmtest'
exit $fail
