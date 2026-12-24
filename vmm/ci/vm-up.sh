#!/bin/bash
# Boot macOS recovery with our init in uvm-vmm, in the background, and wait for
# its serial shell (recovery/shell.sh); then use vmsh.py to run commands.
# State in VMDIR (default $OUT/vm): serial.log, vmm.err, the stdin FIFO.
# Env: FW (firmware dir), OSXKVM (OpenCore tree), CPUS, MEM (e.g. 4G),
# FWNAME (BHYVE or BHYVE-min), OC_LOG (OpenCore's log: serial, or empty for none), NET=1 (virtio-net on vmnet; runs the VMM as
# root), DATA_SIZE (data disk, default 2g), DATA_FS (default JHFS+), BOOT_ARGS, OC_FLAGS (more
# mkopencore.py flags), EARLY (default 1: start the shell from rc.cdrom.sh, about
# 20 s sooner than launchd would; empty for launchd only, and with PID1=uvm), REBUILD=1 (remake the disks),
# PID1/DISABLE (passed to mkrecovery.sh), IGNORE_MSRS=0 (no -w: unknown MSRs then fault; the kernel needs them ignored), FB=0 (no framebuffer), VSOCK=1,
# SMC= (OpenCore's VirtualSMC in place of the VMM's own SMC; it panics the kernel in about 1 of 10 boots),
# OCDEV/RECDEV/DATADEV (disk device model, default ahci-hd; virtio-blk and -W with KCBOOT), VMM_FLAGS,
# UVM_VMM_TRIM (default 1 with KCBOOT: the shorter driver list, no USB, Bluetooth or Thunderbolt drivers; 0 keeps them),
# VCON=1 (virtio console, socket vcon.sock), WAIT=agent (wait for the guest agent's ready line on vsock, in
# ready.json, instead of the serial shell),
# KCBOOT=1 (uvm-vmm loads recovery's kernel collection itself: no firmware, OpenCore or boot.efi),
# NETKEY=KEY (the network driver's entitlement our uvm-net carries: in OpenCore, or in boot.kc for KCBOOT).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}; mkdir -p "$VMDIR"; cd "$VMDIR"
CPUS=${CPUS:-4} MEM=${MEM:-4G} FWNAME=${FWNAME:-BHYVE}
VMM_CORE=${VMM_CORE:-$here/../hv/build/uvm-vmm-core}
. "$here/stopvmm.sh"
stage() { [ -d "${OUT:-}/log" ] && echo "$(date -u +%T) $*" >> "$OUT/log/stages.txt"; return 0; }
stage "vm-up: preparing"
pgrep -f "$VMM_CORE" >/dev/null && { echo "a VM is already running; vm-down.sh first"; exit 1; }
onevm || exit 1
[ "$FWNAME" = BHYVE-min ] && [ -z "${KCBOOT:-}" ] && [ "${MEM%G}" -le 1 ] && { echo "BHYVE-min keeps its own memory at 1 GB: give the VM more than MEM=$MEM"; exit 1; }
[ "${UVM_VMM_FRESH_MEMORY:-0}" = 1 ] && [ -z "${KCBOOT:-}" ] && { echo "UVM_VMM_FRESH_MEMORY=1 is for KCBOOT only: after firmware, memory isn't zero any more and the kernel panics"; exit 1; }
[ -n "${REBUILD:-}" ] && rm -f uvmrec.cdr data.cdr boot.kc boot-uuid
"$here/get-basesystem.sh"
[ -f uvmrec.cdr ] || MODE=session EARLY=${EARLY-$([[ "${PID1:-}" = uvm* ]] || echo 1)} INSPECT=${INSPECT:-0} "$here/../recovery/mkrecovery.sh" "$PWD/BaseSystem.cdr" "$PWD/uvmrec.cdr" "$PWD/facts.txt" || exit 1
if [ -n "${KCBOOT:-}" ] && [ ! -f boot.kc ]; then
  d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage uvmrec.cdr | awk 'NR==1 {print $1}')
  p=$(python3 "$here/../recovery/volumes.py" "$d" | awk -F'\t' '$2 == "Preboot" {print $1}')
  sudo mkdir -p /tmp/uvm-kcpre && sudo mount -t apfs -o rdonly "/dev/$p" /tmp/uvm-kcpre
  k=$(sudo find /tmp/uvm-kcpre -path "*/boot/System/Library/KernelCollections/BootKernelExtensions.kc" | head -1)
  sudo cp "$k" boot.kc && sudo chmod a+rw boot.kc
  echo "$k" | sed -E 's|^/tmp/uvm-kcpre/([^/]+)/.*|\1|' > boot-uuid
  sudo umount /tmp/uvm-kcpre; hdiutil detach "$d" > /dev/null
  [ -n "${NETKEY:-}" ] && python3 "$here/../guest/netkey.py" boot.kc "$NETKEY"
fi
[ -n "${NETKEY:-}" ] && OC_FLAGS="${OC_FLAGS:-} --own-net-entitlement $NETKEY"
if [ ! -f data.cdr ]; then
  rm -rf datadir; mkdir datadir; touch datadir/uvm-session
  hdiutil create -quiet -fs "${DATA_FS:-JHFS+}" -volname uvmdata -size "${DATA_SIZE:-2g}" -layout GPTSPUD -format UDTO -srcfolder datadir data || exit 1
fi
[ "${SMC-1}" = 1 ] && export UVM_VMM_SMC=1 && OC_FLAGS="--kexts= ${OC_FLAGS:-}"
if ! python3 "$here/../recovery/apfsjs.py" uvmrec.cdr; then
  [ -f apfs.efi ] || python3 "$here/../recovery/apfsjs.py" BaseSystem.cdr apfs.efi
  OC_FLAGS="${OC_FLAGS:-} --apfs-driver $PWD/apfs.efi"
fi
rm -rf ocdir; python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" ocdir --memory-mb $(( ${MEM%G} * 1024 )) --csr 0xFEF \
  --boot-args "${BOOT_ARGS:-serial=3}" --log="${OC_LOG-serial}" ${OC_FLAGS:-} >/dev/null
rm -f oc.cdr; python3 "$here/mkesp.py" ocdir oc.cdr || exit 1
cp "$FW/$FWNAME.fd" fw.fd
asroot=(); [ -n "${NET:-}" ] && asroot=(sudo --preserve-env=UVM_VMM_TRACE,UVM_VMM_SMC,UVM_T0,UVM_VMM_KDUMP,UVM_VMM_KDUMP_EXIT,UVM_VMM_KLOAD,UVM_VMM_VSOCK_DEBUG,UVM_VMM_PROF,UVM_VMM_PROF_US,UVM_VMM_NOTES,UVM_VMM_TOUCH_MB,UVM_VMM_SUPERPAGES,UVM_VMM_MEM,UVM_VMM_MEM_MB,UVM_VMM_TSC_DEADLINE,UVM_VMM_PEEK,UVM_VMM_MEMDUMP,UVM_VMM_OSENV,UVM_VMM_SYSTEM_ID,UVM_VMM_FRESH_MEMORY,UVM_VMM_PAGES_LATER,UVM_VMM_PAGE_CHUNK,UVM_VMM_LINKEDIT,UVM_VMM_TRIM,UVM_VMM_DROP_CLASSES,UVM_VMM_DROP_DRIVERS,UVM_VMM_EARLY_CLASSES,UVM_VMM_DEFAULTS,UVM_VMM_AHCI_SLOTS,UVM_VMM_LOWMEM,UVM_VMM_SMALL_RTC,UVM_VMM_CFG_MEM,UVM_VMM_WATCH,UVM_VMM_MARKS,UVM_VMM_BOOT_FLAGS,UVM_VMM_LATE_CPUS,UVM_VMM_SET)
mkdir -p fb vsock; rm -f ready.json vcon.sock
fwarg=(-f bootrom,"$PWD/fw.fd")
[ -n "${KCBOOT:-}" ] && export UVM_VMM_SMC=1 && fwarg=(-f "kcboot,$PWD/boot.kc,$(cat boot-uuid),${BOOT_ARGS:-serial=3}")
[ -n "${KCBOOT:-}" ] && RECDEV=${RECDEV:-virtio-blk} DATADEV=${DATADEV:-virtio-blk} VMM_FLAGS="${VMM_FLAGS:-} -W"
[ -n "${KCBOOT:-}" ] && export UVM_VMM_TRIM=${UVM_VMM_TRIM-1} UVM_VMM_DROP_CLASSES=${UVM_VMM_DROP_CLASSES-IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*}
IGNORE_MSRS=${IGNORE_MSRS-1} FB=${FB-1}; [ "$IGNORE_MSRS" = 0 ] && IGNORE_MSRS=; [ "$FB" = 0 ] && FB=
export UVM_VMM_TRACE=${UVM_VMM_TRACE:-60} UVM_T0=$(python3 -c 'import time; print(time.time())')
echo "$UVM_T0" > t0
if [ "${WAIT:-}" = agent ]; then
  pkill -9 -f "uvmctl.py --vsock $PWD wait-ready"; sudo rm -f vsock/00000002.*
  nohup python3 "$here/uvmctl.py" --vsock "$PWD" wait-ready --t0 t0 --timeout "${BOOT_TIMEOUT:-300}" > ready.json 2> ready.err &
  for i in $(seq 100); do [ -S vsock/00000002.00001b9f ] && break; sleep 0.05; done
fi
rm -f vmm-silent.*
start() {
  onevm || exit 1
  rm -f stdin serial.log vmm.err; mkfifo stdin
  nohup sleep 100000 > stdin 2>/dev/null &
  echo $! > stdin-holder.pid
  stage "vm-up: starting the VMM${NET:+, vmnet}"
  nohup ${asroot[@]+"${asroot[@]}"} "$VMM_CORE" -A -H -P -u ${IGNORE_MSRS:+-w} ${VMM_FLAGS:-} -c "$CPUS" -m "$MEM" -s 0:0,hostbridge \
    -s 2,${OCDEV:-ahci-hd},"$PWD/oc.cdr" -s 3,${RECDEV:-ahci-hd},"$PWD/uvmrec.cdr" -s 5,${DATADEV:-ahci-hd},"$PWD/data.cdr" \
    ${FB:+-s 4,fbuf,w=1280,h=800,dump="$PWD/fb"} ${NET:+-s 6,virtio-net} ${VSOCK:+-s 7,virtio-sock,guest_cid=3,path="$PWD/vsock"} ${VCON:+-s 8,virtio-console,uvm="$PWD/vcon.sock"} -s 31,lpc -l com1,stdio "${fwarg[@]}" \
    < stdin 2> vmm.err | nohup python3 "$here/ts.py" serial.log > /dev/null 2>&1 &
}
# Two firmware starts printed nothing while the VMM ran on (runs 51498685485, 51491573145), cause unknown: keep what shows where it is, then start again.
restart_silent() {
  echo "no output after $i s: starting again"; stage "vm-up: no output, starting again"
  for p in $(pgrep -f "$VMM_CORE"); do sudo -n sample "$p" 2 2>/dev/null; done > vmm-silent.sample
  cp vmm.err vmm-silent.err
  "$here/vm-down.sh"; start
}
start
for i in $(seq "${BOOT_TIMEOUT:-300}"); do
  sleep 1
  [ -n "${NET:-}" ] && [ -S vsock/connect ] && sudo chmod 777 vsock/connect vcon.sock 2>/dev/null
  if [ "${WAIT:-}" = agent ]; then [ -s ready.json ] && break
  else grep -q "UVM-SHELL ready" serial.log 2>/dev/null && break; fi
  grep -qa "panic(cpu" serial.log 2>/dev/null && { sleep 2; echo "the kernel panicked"; break; }
  [ "$i" -gt 5 ] && ! pgrep -f "$VMM_CORE" >/dev/null && { echo "uvm-vmm exited"; tail -20 vmm.err; break; }
  [[ "$i" = 45 && ! -s serial.log && ${BOOT_ARGS:-} != *serial=0* ]] && { echo "no serial output after $i s"
    sudo sample "$(pgrep -f "$VMM_CORE" | tail -1)" 2 -file vmm-sample.txt > /dev/null 2>&1; tail -20 vmm.err; break; }
  [ "$i" = 25 ] && [ -z "${KCBOOT:-}" ] && [ ! -s serial.log ] && restart_silent
  # OpenCore sometimes stops at its menu instead of booting; Enter on the serial console picks the default
  case $i in 45|90) grep -q "Darwin Kernel\|UVM-" serial.log || { echo "no kernel after $i s: Enter at OpenCore's menu"; printf '\r' > stdin; } ;; esac
done
stage "vm-up: wait over"
python3 "$here/milestones.py" serial.log
grep -a "UVM-INIT\|UVM-SHELL" serial.log | cut -c1-160
[ "${WAIT:-}" = agent ] && { cat ready.json; [ -s ready.json ]; exit; }
grep -q "UVM-SHELL ready" serial.log
