#!/bin/bash
# Boot bhyve's UEFI firmware in uvm-vmm and time it from the serial console.
# Needs FW (build-edk2.sh output with BHYVE.fd).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
VMM=${VMM:-$here/../hv/build/uvm-vmm-core}
OUT=${OUT:-$PWD/out-vmm}; mkdir -p "$OUT"; cd "$OUT"
# The debug build logs every PEI/DXE step to COM1.
cp "$FW/BHYVE-debug.fd" fw.fd 2>/dev/null || cp "$FW/BHYVE.fd" fw.fd
export UVM_VMM_TRACE=5 UVM_VMM_TIMEOUT=45  # the core powers itself off
# The core wants a stdin it can kevent(); give it a FIFO held open by a tail
# whose output goes nowhere else, so nothing keeps this step's pipe open.
rm -f vmm-stdin; mkfifo vmm-stdin; tail -f /dev/null > vmm-stdin 2>/dev/null & stdin_pid=$!
export UVM_T0=$(python3 -c 'import time; print(time.time())')
mkdir -p fb-fw
"$VMM" -A -H -P -u -w -c 2 -m 2G -s 0:0,hostbridge -s 4,fbuf,w=1024,h=768,dump="$PWD/fb-fw" \
  -s 31,lpc -l com1,stdio \
  -f bootrom,"$PWD/fw.fd" < vmm-stdin 2> vmm.err | python3 "$here/ts.py" serial-fw.log &
pid=$!
for i in $(seq 60); do
  sleep 1
  grep -qE 'Shell> |UEFI Interactive Shell|Press ESC' serial-fw.log 2>/dev/null && { sleep 3; break; }
  kill -0 $pid 2>/dev/null || { echo "uvm-vmm exited at ${i}s"; break; }
done
. "$here/stopvmm.sh"; stopvmm "$VMM" $pid; kill $stdin_pid 2>/dev/null
python3 - serial-fw.log <<'PY'
import re, sys
lines = []
for raw in open(sys.argv[1], errors="replace"):
    t, _, s = raw.rstrip("\n").partition(" ")
    try: lines.append((float(t), s))
    except ValueError: pass
for name, rx in [("first output", r"\S"), ("PEI/DXE", r"DXE|PEI|Loading driver"),
                 ("BDS", r"BdsDxe|Boot0"), ("shell banner", r"UEFI Interactive Shell"),
                 ("shell prompt", r"Shell>|Press ESC")]:
    hit = next(((t, s) for t, s in lines if re.search(rx, s)), None)
    print("%-14s %s" % (name, "%7.3f s  %s" % (hit[0], hit[1][:80]) if hit else "-"))
PY
echo "-- serial tail"; tail -15 serial-fw.log; echo "-- stderr"; tail -20 vmm.err
for f in fb-fw/*.ppm; do [ -f "$f" ] && sips -s format png "$f" --out "${f%.ppm}.png" >/dev/null 2>&1 && rm "$f"; done
echo "-- screen text"; "$here/ocr.sh" fb-fw | cut -c1-160 | tail -40
