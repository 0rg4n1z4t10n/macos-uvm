#!/bin/bash
# Boot macOS recovery with our init in uvm-vmm, in the background, and wait for
# its serial shell (recovery/shell.sh); then use vmsh.py to run commands.
# State in VMDIR (default $OUT/vm): serial.log, vmm.err, the stdin FIFO.
# Env: FW (firmware dir), OSXKVM (OpenCore tree), CPUS, MEM (e.g. 4G),
# FWNAME (BHYVE or BHYVE-min), NET=1 (virtio-net on vmnet; runs the VMM as
# root), DATA_SIZE (data disk, default 8g), DATA_FS (default JHFS+), BOOT_ARGS, OC_FLAGS (more
# mkopencore.py flags), REBUILD=1 (remake the disks).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}; mkdir -p "$VMDIR"; cd "$VMDIR"
CPUS=${CPUS:-4} MEM=${MEM:-4G} FWNAME=${FWNAME:-BHYVE}
VMM_CORE=${VMM_CORE:-$here/../hv/build/uvm-vmm-core}
. "$here/stopvmm.sh"
pgrep -f "$VMM_CORE" >/dev/null && { echo "a VM is already running; vm-down.sh first"; exit 1; }
[ -n "${REBUILD:-}" ] && rm -f uvmrec.cdr data.cdr
"$here/get-basesystem.sh"
[ -f uvmrec.cdr ] || INSPECT=${INSPECT:-0} "$here/../recovery/mkrecovery.sh" "$PWD/BaseSystem.cdr" "$PWD/uvmrec.cdr" "$PWD/facts.txt" || exit 1
if [ ! -f data.cdr ]; then
  mkfile -n "${DATA_SIZE:-8g}" data.cdr
  dd=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage data.cdr | awk 'NR==1 {print $1}')
  # APFS on a large sparse file can stall the runner's disk for minutes (it unmaps the whole range)
  diskutil eraseDisk "${DATA_FS:-JHFS+}" uvmdata GPT "$dd" >/dev/null && touch /Volumes/uvmdata/uvm-session
  hdiutil detach "$dd" >/dev/null || exit 1
fi
rm -rf ocdir; python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" ocdir --memory-mb $(( ${MEM%G} * 1024 )) --csr 0xFEF \
  --boot-args "${BOOT_ARGS:-serial=3}" --log= ${OC_FLAGS:-} >/dev/null
rm -f oc.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD -format UDTO -srcfolder ocdir oc
cp "$FW/$FWNAME.fd" fw.fd
rm -f stdin serial.log vmm.err; mkfifo stdin
nohup sleep 100000 > stdin 2>/dev/null &
echo $! > stdin-holder.pid
asroot=(); [ -n "${NET:-}" ] && asroot=(sudo --preserve-env=UVM_VMM_TRACE,UVM_VMM_SMC,UVM_T0)
export UVM_VMM_TRACE=0 UVM_T0=$(python3 -c 'import time; print(time.time())')
nohup ${asroot[@]+"${asroot[@]}"} "$VMM_CORE" -A -H -P -u -w -c "$CPUS" -m "$MEM" -s 0:0,hostbridge \
  -s 2,ahci-hd,"$PWD/oc.cdr" -s 3,ahci-hd,"$PWD/uvmrec.cdr" -s 5,ahci-hd,"$PWD/data.cdr" \
  ${NET:+-s 6,virtio-net} -s 31,lpc -l com1,stdio -f bootrom,"$PWD/fw.fd" \
  < stdin 2> vmm.err | nohup python3 "$here/ts.py" serial.log > /dev/null 2>&1 &
for i in $(seq "${BOOT_TIMEOUT:-300}"); do
  sleep 1
  grep -q "UVM-SHELL ready" serial.log 2>/dev/null && break
  [ "$i" -gt 5 ] && ! pgrep -f "$VMM_CORE" >/dev/null && { echo "uvm-vmm exited"; tail -20 vmm.err; break; }
done
python3 "$here/milestones.py" serial.log
grep -a "UVM-INIT\|UVM-SHELL" serial.log | cut -c1-160
grep -q "UVM-SHELL ready" serial.log
