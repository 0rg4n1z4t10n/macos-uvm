#!/bin/bash
# Boot bhyve's UEFI firmware in uvm-vmm and time it from the serial console.
# Needs FW (build-edk2.sh output with BHYVE.fd, BHYVE-debug.fd). Runs the
# release build, then the debug build that logs each PEI/DXE step to COM1.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
VMM=${VMM:-$here/../hv/build/uvm-vmm-core}
OUT=${OUT:-$PWD/out-vmm}; mkdir -p "$OUT"; cd "$OUT"
. "$here/stopvmm.sh"
# Which virtio drivers does x86 macOS have (agent transport)? The host is macOS 15 Intel.
echo "== virtio kexts on this host"
ls /System/Library/Extensions /System/Library/DriverExtensions 2>/dev/null | grep -i virt
kmutil inspect -B /System/Library/KernelCollections/BootKernelExtensions.kc 2>/dev/null | grep -i virt
kmutil inspect -S /System/Library/KernelCollections/SystemKernelExtensions.kc 2>/dev/null | grep -i virt
for fw in BHYVE BHYVE-min ${BOOT_DEBUG:+BHYVE-debug}; do
  [ -f "$FW/$fw.fd" ] || continue
  echo "== uvm-vmm + $fw.fd"
  cp "$FW/$fw.fd" "$fw.fd"
  onevm || exit 1
  export UVM_VMM_TRACE=5 UVM_VMM_TIMEOUT=25  # the core powers itself off
  # The core wants a stdin it can kevent(); give it a FIFO held open by a tail
  # whose output goes nowhere else, so nothing keeps this step's pipe open.
  rm -f vmm-stdin; mkfifo vmm-stdin; tail -f /dev/null > vmm-stdin 2>/dev/null & stdin_pid=$!
  export UVM_T0=$(python3 -c 'import time; print(time.time())')
  mkdir -p "fb-$fw"
  "$VMM" -A -H -P -u -w -c 2 -m 2G -s 0:0,hostbridge -s 4,fbuf,w=1024,h=768,dump="$PWD/fb-$fw" \
    -s 31,lpc -l com1,stdio \
    -f bootrom,"$PWD/$fw.fd" < vmm-stdin 2> "vmm-$fw.err" | python3 "$here/ts.py" "serial-$fw.log" &
  pid=$!
  for i in $(seq 30); do
    sleep 1
    grep -qE 'Shell> |UEFI Interactive Shell|Press ESC' "serial-$fw.log" 2>/dev/null && { sleep 3; break; }
    kill -0 $pid 2>/dev/null || { echo "uvm-vmm exited at ${i}s"; break; }
  done
  stopvmm "$VMM" $pid; kill $stdin_pid 2>/dev/null; wait $stdin_pid 2>/dev/null
  python3 - "serial-$fw.log" <<'PY'
import re, sys
lines = []
for raw in open(sys.argv[1], errors="replace"):
    t, _, s = raw.strip().partition(" ")
    s = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", s)
    try: lines.append((float(t), s))
    except ValueError: pass
for name, rx in [("first output", r"\S"), ("PEI/DXE", r"DXE|PEI|Loading driver"),
                 ("BDS", r"BdsDxe|Boot0"), ("no boot device", r"No bootable|failed to load Boot|Boot Manager"), ("shell banner", r"UEFI Interactive Shell"),
                 ("shell prompt", r"Shell>|Press ESC")]:
    hit = next(((t, s) for t, s in lines if re.search(rx, s)), None)
    print("%-14s %s" % (name, "%7.3f s  %s" % (hit[0], hit[1][:80]) if hit else "-"))
gaps = sorted(((lines[i][0] - lines[i - 1][0], lines[i - 1][1], lines[i][1]) for i in range(1, len(lines))), reverse=True)[:12]
print("-- longest gaps between serial lines (s, line before -> line after)")
for g, a, b in gaps:
    print("%6.2f  %s  ->  %s" % (g, a[:70], b[:70]))
PY
  echo "-- serial ($(wc -l < "serial-$fw.log") lines), head and tail"
  head -15 "serial-$fw.log" | cut -c1-160; echo ...; tail -25 "serial-$fw.log" | cut -c1-160
  echo "-- stderr"; grep -v "vmx_set_ctlreg\|uvm-vmm: vcpu" "vmm-$fw.err" | head -20; grep "uvm-vmm: vcpu" "vmm-$fw.err" | tail -4
  for f in "fb-$fw"/*.ppm; do [ -f "$f" ] && sips -s format png "$f" --out "${f%.ppm}.png" >/dev/null 2>&1 && rm "$f"; done
  echo "-- screen text"; "$here/ocr.sh" "fb-$fw" | cut -c1-160 | tail -30
done
