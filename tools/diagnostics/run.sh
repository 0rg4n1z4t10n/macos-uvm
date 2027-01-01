#!/bin/bash
# run.sh FOLDER OUT [plain | opencore]: starts the Apple Diagnostics that get.py put into FOLDER in QEMU with KVM and keeps the serial port's lines and pictures of the screen in OUT.
# "opencore" puts OpenCore in between, which gives the program Apple's protocols and a Mac's model; OPENCORE is its unpacked X64 folder. MODEL: the Mac to be. SECONDS_: how long. KEYS: what to press after KEYS_AT seconds, in QEMU's names.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) from=$(realpath "$1") out=$2 way=${3:-opencore}
mkdir -p "$out"; out=$(realpath "$out"); cd "$out"
[ -s trace.efi ] || bash "$here/trace.sh" trace.efi
fat() { truncate -s "$2M" "$1"; mformat -i "$1" -F -T $(($2 * 2048)) ::; }
fat disk.img 128
mcopy -s -i disk.img "$from/System" ::
[ ! -s "$from/font" ] || mcopy -i disk.img "$from/font" ::
if [ "$way" = plain ]; then
  mmd -i disk.img ::EFI ::EFI/BOOT; mcopy -i disk.img trace.efi ::EFI/BOOT/BOOTX64.EFI
  smbios=(-smbios "type=1,manufacturer=Apple Inc.,product=$(sed s/,/,,/g <<< "${MODEL:-iMac19,1}"),version=1.0,serial=W00000000001,sku=System SKU#,family=iMac" -smbios "type=2,manufacturer=Apple Inc.,product=${BOARD:-Mac-AA95B1DDAB278B95},serial=M0000000000000001,version=1.0"
    -smbios "type=3,manufacturer=Apple Inc.,version=${BOARD:-Mac-AA95B1DDAB278B95}" -smbios "type=0,vendor=Apple Inc.,version=1968.140.7.0.0,date=01/01/2023")
else
  mcopy -i disk.img trace.efi ::System/Library/CoreServices/boot.efi
  python3 "$here/opencore.py" "$OPENCORE" oc "${MODEL:-iMac19,1}" ${WITHOUT:-}
  mcopy -s -i disk.img oc/EFI ::
  smbios=()
fi
cp /usr/share/OVMF/OVMF_VARS_4M.fd vars.fd
qemu-system-x86_64 -machine q35 -accel kvm -cpu host -smp 2 -m 4096 -display none -nodefaults -no-reboot -vga std -serial file:serial.log -monitor unix:mon,server,nowait -device qemu-xhci -device usb-kbd -device usb-tablet \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=vars.fd -drive if=none,id=d0,format=raw,file=disk.img -device ide-hd,drive=d0,bus=ide.0,bootindex=0 "${smbios[@]}" ${QEMU_FLAGS:-} & pid=$!
for s in $(seq "${SECONDS_:-60}"); do
  sleep 1; kill -0 $pid 2> /dev/null || { echo "the VM ended after $s s"; break; }
  case $s in 5 | 10 | 15 | 20 | 30 | 35 | 40 | 50 | 60 | 75 | 90 | 120 | 150 | 180) echo "screendump $out/at$s.ppm" | nc -U -q 1 mon > /dev/null || true ;; esac
  if [ "$s" = "${KEYS_AT:-31}" ]; then for k in ${KEYS:-}; do echo "sendkey $k" | nc -U -q 1 mon > /dev/null || true; sleep 1; done; fi
done
echo quit | nc -U -q 1 mon > /dev/null 2>&1 || true; wait $pid 2> /dev/null || true
mcopy -n -i disk.img "::*.log" . 2> /dev/null || true
