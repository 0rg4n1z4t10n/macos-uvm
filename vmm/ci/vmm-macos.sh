#!/bin/bash
# Boot this runner's macOS recoveryOS in uvm-vmm: bhyve UEFI -> OpenCore ->
# boot.efi -> XNU, timed from the serial console. Needs FW and OSXKVM.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
VMM=${VMM:-$here/../hv/build/uvm-vmm-core}
OUT=${OUT:-$PWD/out-vmm}; mkdir -p "$OUT/fb"; cd "$OUT"
SECS=${SECS:-150}
"$here/get-basesystem.sh"
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-dir >/dev/null
rm -f oc.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD \
  -format UDTO -srcfolder oc-dir oc
cp "$FW/BHYVE.fd" fw.fd
export UVM_VMM_TRACE=10 UVM_VMM_TIMEOUT=$((SECS + 15))  # the core powers itself off
# The core wants a stdin it can kevent(); give it a FIFO held open by a tail
# whose output goes nowhere else, so nothing keeps this step's pipe open.
rm -f vmm-stdin; mkfifo vmm-stdin; tail -f /dev/null > vmm-stdin 2>/dev/null & stdin_pid=$!
export UVM_T0=$(python3 -c 'import time; print(time.time())')
"$VMM" -A -H -P -u -w -c 4 -m 4G -s 0:0,hostbridge \
  -s 2,ahci-hd,"$PWD/oc.cdr" -s 3,ahci-hd,"$PWD/BaseSystem.cdr" \
  -s 4,fbuf,w=1280,h=800,dump="$PWD/fb" -s 31,lpc -l com1,stdio \
  -f bootrom,"$PWD/fw.fd" < vmm-stdin 2> vmm-macos.err | python3 "$here/ts.py" serial-vmm-macos.log &
pid=$!
for i in $(seq "$SECS"); do
  sleep 1
  grep -qE 'panic\(' serial-vmm-macos.log 2>/dev/null && { echo "panic at ${i}s"; sleep 5; break; }
  kill -0 $pid 2>/dev/null || { echo "uvm-vmm exited at ${i}s"; break; }
done
. "$here/stopvmm.sh"; stopvmm "$VMM" $pid; kill $stdin_pid 2>/dev/null
python3 "$here/milestones.py" serial-vmm-macos.log | tee milestones-vmm-macos.txt
for f in fb/*.ppm; do [ -f "$f" ] && sips -s format png "$f" --out "${f%.ppm}.png" >/dev/null 2>&1 && rm "$f"; done
echo "-- screen text"; "$here/ocr.sh" fb | cut -c1-160 | tail -60
echo "-- serial tail"; tail -25 serial-vmm-macos.log; echo "-- stderr"; grep -v "vmx_set_ctlreg\|uvm-vmm: vcpu" vmm-macos.err | head -25; grep "uvm-vmm: vcpu" vmm-macos.err | tail -4
