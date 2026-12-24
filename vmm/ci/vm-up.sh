#!/bin/bash
# Boot macOS recovery with our init in uvm-vmm, in the background, and wait for
# its serial shell (recovery/shell.sh); then use vmsh.py to run commands.
# State in VMDIR (default $OUT/vm): serial.log, vmm.err, the stdin FIFO.
# Env: FW (firmware dir), OSXKVM (OpenCore tree), CPUS, MEM (e.g. 4G),
# FWNAME (BHYVE or BHYVE-min), OC_LOG (OpenCore's log: serial, or empty for none), NET=1 (virtio-net on vmnet; runs the VMM as
# root), DATA_SIZE (data disk, default 2g), DATA_FS (default JHFS+), BOOT_ARGS, OC_FLAGS (more
# mkopencore.py flags), EARLY (default 1: start the shell from rc.cdrom.sh, about
# 20 s sooner than launchd would; empty for launchd only), REBUILD=1 (remake the disks),
# PID1/DISABLE (passed to mkrecovery.sh), WIRE=0 (no -w: unknown MSRs fault), PAUSE_EXIT=0 (no -P), FB=0 (no framebuffer), VSOCK=1,
# OCDEV/RECDEV/DATADEV (disk device model, default ahci-hd), VMM_FLAGS. The core also sees the
# UVM_VMM_* switches listed in vmm/README.md ("Speed switches"); its timeline goes to vmm.err.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}; mkdir -p "$VMDIR"; cd "$VMDIR"
CPUS=${CPUS:-4} MEM=${MEM:-4G} FWNAME=${FWNAME:-BHYVE}
VMM_CORE=${VMM_CORE:-$here/../hv/build/uvm-vmm-core}
. "$here/stopvmm.sh"
pgrep -f "$VMM_CORE" >/dev/null && { echo "a VM is already running; vm-down.sh first"; exit 1; }
[ -n "${REBUILD:-}" ] && rm -f uvmrec.cdr data.cdr
"$here/get-basesystem.sh"
[ -f uvmrec.cdr ] || MODE=session EARLY=${EARLY-1} INSPECT=${INSPECT:-0} "$here/../recovery/mkrecovery.sh" "$PWD/BaseSystem.cdr" "$PWD/uvmrec.cdr" "$PWD/facts.txt" || exit 1
if [ ! -f data.cdr ]; then
  rm -rf datadir; mkdir datadir; touch datadir/uvm-session
  hdiutil create -quiet -fs "${DATA_FS:-JHFS+}" -volname uvmdata -size "${DATA_SIZE:-2g}" -layout GPTSPUD -format UDTO -srcfolder datadir data || exit 1
fi
rm -rf ocdir; python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" ocdir --memory-mb $(( ${MEM%G} * 1024 )) --csr 0xFEF \
  --boot-args "${BOOT_ARGS:-serial=3}" --log="${OC_LOG-serial}" ${OC_FLAGS:-} >/dev/null
rm -f oc.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD -format UDTO -srcfolder ocdir oc
cp "$FW/$FWNAME.fd" fw.fd
rm -f stdin serial.log vmm.err; mkfifo stdin
nohup sleep 100000 > stdin 2>/dev/null &
echo $! > stdin-holder.pid
asroot=(); [ -n "${NET:-}" ] && asroot=(sudo --preserve-env=UVM_VMM_TRACE,UVM_VMM_SMC,UVM_T0,UVM_VMM_KDUMP,UVM_VMM_KDUMP_EXIT,UVM_VMM_KLOAD,UVM_VMM_VSOCK_DEBUG,UVM_VMM_TIMELINE,UVM_VMM_RUN_UNTIL,UVM_VMM_MEM,UVM_VMM_MEM_MB,UVM_VMM_MEM_THREADS,UVM_VMM_FASTBLK,UVM_VMM_VMCS_FULL)
mkdir -p fb vsock
WIRE=${WIRE-1} FB=${FB-1} PAUSE_EXIT=${PAUSE_EXIT-1}; [ "$PAUSE_EXIT" = 0 ] && PAUSE_EXIT=; [ "$WIRE" = 0 ] && WIRE=; [ "$FB" = 0 ] && FB=
export UVM_VMM_TRACE=60 UVM_T0=$(python3 -c 'import time; print(time.time())')
echo "$UVM_T0" > t0
nohup ${asroot[@]+"${asroot[@]}"} "$VMM_CORE" -A -H ${PAUSE_EXIT:+-P} -u ${WIRE:+-w} ${VMM_FLAGS:-} -c "$CPUS" -m "$MEM" -s 0:0,hostbridge \
  -s 2,${OCDEV:-ahci-hd},"$PWD/oc.cdr" -s 3,${RECDEV:-ahci-hd},"$PWD/uvmrec.cdr" -s 5,${DATADEV:-ahci-hd},"$PWD/data.cdr" \
  ${FB:+-s 4,fbuf,w=1280,h=800,dump="$PWD/fb"} ${NET:+-s 6,virtio-net} ${VSOCK:+-s 7,virtio-sock,guest_cid=3,path="$PWD/vsock"} -s 31,lpc -l com1,stdio -f bootrom,"$PWD/fw.fd" \
  < stdin 2> vmm.err | nohup python3 "$here/ts.py" serial.log > /dev/null 2>&1 &
for i in $(seq "${BOOT_TIMEOUT:-300}"); do
  sleep 1
  grep -q "UVM-SHELL ready" serial.log 2>/dev/null && break
  [ "$i" -gt 5 ] && ! pgrep -f "$VMM_CORE" >/dev/null && { echo "uvm-vmm exited"; tail -20 vmm.err; break; }
  # OpenCore sometimes stops at its menu instead of booting; Enter on the serial console picks the default
  case $i in 45|90) grep -q "Darwin Kernel\|UVM-INIT" serial.log || { echo "no kernel after $i s: Enter at OpenCore's menu"; printf '\r' > stdin; } ;; esac
done
python3 "$here/milestones.py" serial.log
grep -a "UVM-INIT\|UVM-SHELL" serial.log | cut -c1-160
grep -q "UVM-SHELL ready" serial.log
