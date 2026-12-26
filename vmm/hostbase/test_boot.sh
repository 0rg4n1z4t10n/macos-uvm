#!/bin/bash
# boot() in ci/lib.sh and stopvmm in ../ci/stopvmm.sh with stand-ins for the VMM and the guest, and a pgrep that never finds anything: a VM that runs isn't given up, one that ends is.
set -u
here=$(cd "$(dirname "$0")" && pwd); t=$(mktemp -d); trap '[ "$BASHPID" != "$$" ] || rm -rf "$t"' EXIT; cd "$t"; mkdir bin ci log
export GITHUB_WORKSPACE=$here/../.. PATH=$t/bin:$PATH LIMIT=8; unset NET
printf '#!/bin/sh\nexit 1\n' > bin/pgrep; chmod +x bin/pgrep
cat > ci/uvmctl.py <<'P'
import json, os, sys, time
if "wait-ready" in sys.argv:
    time.sleep(float(os.environ["ANSWERS_AFTER"])); print(json.dumps({"t": 1.0})); print(json.dumps({"t": 1.5, "status": 0}))
P
. "$here/ci/lib.sh"; B=$t/ci
start() { touch "$VMDIR/serial.log"; ( exec -a uvm-vmm-core sleep "$1" ) > /dev/null 2>&1 & echo $! > "$VMDIR/uvm-vmm.pid"; }
bad() { echo "FAILED: $1"; exit 1; }
ANSWERS_AFTER=3 boot runs start 20 > out 2>&1; grep -q "ROW runs *1.00 1.50" out || { cat out; bad "a running VM was given up"; }
. "$here/../ci/stopvmm.sh"; vm_ended /x/uvm-vmm-core "$(cat vm-runs/uvm-vmm.pid)" && bad "a running VM counts as ended"
kill "$(cat vm-runs/uvm-vmm.pid)"; sleep 0.3; vm_ended /x/uvm-vmm-core "$(cat vm-runs/uvm-vmm.pid)" || bad "an ended VM counts as running"
s=$SECONDS; ANSWERS_AFTER=30 boot ends start 1 > out 2>&1; grep -q "ends: the VMM has ended" out && [ $((SECONDS - s)) -lt 10 ] || { cat out; bad "a VM that ended wasn't noticed"; }
s=$SECONDS; ANSWERS_AFTER=30 boot never false > out 2>&1; grep -q "never ran" out && [ $((SECONDS - s)) -lt 10 ] || { cat out; bad "a VM that never ran wasn't noticed"; }
printf '#!/bin/sh\n[ -f "%s/looked" ] && exit 0; touch "%s/looked"; exit 1\n' "$t" "$t" > bin/pgrep
seen -f uvm-vmm-core || bad "seen gave up after one look missed a running VM"
printf '#!/bin/sh\nexit 1\n' > bin/pgrep; onevm || bad "onevm saw a VM where none runs"
echo "test_boot.sh: all good"
