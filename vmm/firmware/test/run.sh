#!/bin/bash
# Boot a firmware in the QEMU of qemu/build.sh and count its exits.
# run.sh FW.fd OUTDIR SLOT:MODEL:DISK.img... (MODEL: ahci or virtio)
# Env: QEMU (qemu/build.sh's DIR), MEM (MB, 2048), CPUS, TIMEOUT (s, 60),
# MAGIC=off (no fast disk port), BARS=off (leave PCI to the firmware),
# FBUF=1 (a framebuffer in slot 4), TSC_KHZ (tell the firmware through CPUID
# leaf 0x40000010; unset: it has to measure), PLUGIN=0, CPU (QEMU model, max), UNTIL (stop when this
# line shows on the serial port), SERIAL (QEMU's -serial), QEMU_ARGS.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); H=$here/../../hv/src
QEMU=${QEMU:-/tmp/qemu} MEM=${MEM:-2048} CPUS=${CPUS:-1}
fw=$1 out=$2; shift 2; mkdir -p "$out"
gcc -w -include sys/param.h -include uuid/uuid.h -DNBBY=8 -I"$H/include" -o "$out/vmtables" \
  "$here/vmtables.c" "$H/lib/acpitbl.c" "$H/lib/smbiostbl.c" "$H/lib/md5c.c"
low=$(( MEM > 3072 ? 3072 : MEM ))
"$out/vmtables" "$out/tables.bin" $((low << 20)) $(( (MEM - low) << 20 )) "$CPUS"
args=() disks=
for d in "$@"; do
  IFS=: read -r slot model img <<<"$d"
  disks+="${disks:+;}$slot=$img"
  args+=(-drive "if=none,id=d$slot,format=raw,file.locking=off,file=$img")
  case $model in
    ahci) args+=(-device "ich9-ahci,id=ahci$slot,addr=$slot" -device "ide-hd,bus=ahci$slot.0,drive=d$slot") ;;
    virtio) args+=(-device "virtio-blk-pci,addr=$slot,drive=d$slot,disable-modern=on") ;;
  esac
done
[ -n "${TSC_KHZ:-}" ] && export UVM_TSC_KHZ=$TSC_KHZ
[ "${PLUGIN:-1}" = 1 ] && args+=(-plugin "$QEMU/build/exits.so,out=$out/exits.txt,pages=$out/pages.txt")
[ -n "${FBUF:-}" ] && args+=(-device "uvm-fbuf,addr=4") 
rm -f "$out/serial.log" "$out/vmm.err"
"$QEMU/build/qemu-system-x86_64" -L "$QEMU/src/pc-bios" -M "pc,hpet=on,vmport=off,max-ram-below-4g=3G" -accel tcg -cpu ${CPU:-max} -smp "$CPUS" -m "$MEM" \
  -nodefaults -no-user-config -display none -no-reboot -bios "$fw" \
  -device loader,file="$out/tables.bin",addr=0xF1000,force-raw=on \
  -device "uvm-bhyve,disks=$disks,magic=${MAGIC:-on},bars=${BARS:-on}" \
  -serial "${SERIAL:-file:$out/serial.log}" "${args[@]}" ${QEMU_ARGS:-} 2> "$out/vmm.err" &
pid=$!
for _ in $(seq $(( ${TIMEOUT:-60} * 5 ))); do
  sleep 0.2
  kill -0 $pid 2>/dev/null || break
  [ -n "${UNTIL:-}" ] && grep -aq "$UNTIL" "$out/serial.log" 2>/dev/null && break
done
kill $pid 2>/dev/null || true
wait $pid || true
