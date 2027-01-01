#!/bin/bash
# run.sh FOLDER OUT [plain | opencore]: starts the Apple Diagnostics that get.py put into FOLDER in QEMU with KVM and keeps the serial port's lines and pictures of the screen in OUT.
# "opencore" puts OpenCore in between, which gives the program Apple's protocols and a Mac's model; OPENCORE is its unpacked X64 folder. MODEL: the Mac to be. SECONDS_: how long.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) from=$(realpath "$1") out=$2 way=${3:-opencore}
mkdir -p "$out"; out=$(realpath "$out"); cd "$out"
[ -s trace.efi ] || bash "$here/trace.sh" trace.efi
fat() { truncate -s "$2M" "$1"; mformat -i "$1" -F -T $(($2 * 2048)) ::; }
fat diag.img 64
mcopy -s -i diag.img "$from/System" ::
drives=(-drive "if=none,id=d1,format=raw,file=diag.img" -device ide-hd,drive=d1,bus=ide.1)
if [ "$way" = plain ]; then
  mmd -i diag.img ::EFI ::EFI/BOOT; mcopy -i diag.img trace.efi ::EFI/BOOT/BOOTX64.EFI
else
  mcopy -i diag.img trace.efi ::System/Library/CoreServices/boot.efi
  python3 "$here/opencore.py" "$OPENCORE" oc "${MODEL:-iMac19,1}"
  fat oc.img 64; mcopy -s -i oc.img oc/EFI ::
  drives+=(-drive "if=none,id=d0,format=raw,file=oc.img" -device ide-hd,drive=d0,bus=ide.0,bootindex=0)
fi
cp /usr/share/OVMF/OVMF_VARS_4M.fd vars.fd
qemu-system-x86_64 -machine q35 -accel kvm -cpu host -smp 2 -m 4096 -display none -nodefaults -no-reboot -vga std -serial file:serial.log -monitor unix:mon,server,nowait -device qemu-xhci -device usb-kbd -device usb-tablet \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=vars.fd "${drives[@]}" ${QEMU_FLAGS:-} & pid=$!
for s in $(seq "${SECONDS_:-60}"); do
  sleep 1; kill -0 $pid 2> /dev/null || { echo "the VM ended after $s s"; break; }
  case $s in 5 | 10 | 15 | 20 | 30 | 45 | 60 | 90 | 120) echo "screendump $out/at$s.ppm" | nc -U -q 1 mon > /dev/null || true ;; esac
  if [ "$s" = 12 ]; then for k in ${KEYS:-}; do echo "sendkey $k" | nc -U -q 1 mon > /dev/null || true; done; fi
done
echo quit | nc -U -q 1 mon > /dev/null 2>&1 || true; wait $pid 2> /dev/null || true
