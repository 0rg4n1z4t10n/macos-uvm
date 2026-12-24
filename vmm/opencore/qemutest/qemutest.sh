#!/bin/bash
# Boot an OpenCore folder made by mkopencore.py in QEMU (TCG, so on any Linux
# machine), with a stand-in for boot.efi and for the kernel collection, and show
# what the stand-in saw. Says whether a config gets as far as boot.efi, whether
# OpenCore reads the KC itself, and the order of a patched OpenCore's timeline
# marks; the times mean nothing for a real VM.
# Usage: EDK2=TREE qemutest.sh OC_FOLDER WORK_DIR   (WORK_DIR is made; needs qemu, ovmf, mtools, sgdisk, clang, lld)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
oc=$1 work=$2
mkdir "$work"
clang -target x86_64-unknown-windows -O2 -ffreestanding -fshort-wchar -mno-red-zone -nostdlib \
  -I "$EDK2/MdePkg/Include" -I "$EDK2/MdePkg/Include/X64" -fuse-ld=lld -Wl,-entry:efi_main -Wl,-subsystem:efi_application \
  -o "$work/boot.efi" "$here/fakeboot.c"
python3 "$here/../kcopen/fake-kc.py" "$work/fake.kc"
disk() {  # NAME SIZE_MB GPT_TYPE
  truncate -s "$2M" "$work/$1"
  sgdisk -n 1:2048:0 -t "1:$3" "$work/$1" >/dev/null
  mformat -i "$work/$1@@1M" -F -T $((($2 - 2) * 2048)) ::
}
disk oc.img 80 EF00
mcopy -s -i "$work/oc.img@@1M" "$oc/EFI" ::
# The APFS partition type is what the default ScanPolicy looks for; the volume is FAT.
disk mac.img 120 7C3457EF-0000-11AA-AA11-00306543ECAC
mmd -i "$work/mac.img@@1M" ::System ::System/Library ::System/Library/CoreServices ::System/Library/KernelCollections
mcopy -i "$work/mac.img@@1M" "$work/boot.efi" ::System/Library/CoreServices/boot.efi
mcopy -i "$work/mac.img@@1M" "$work/fake.kc" ::System/Library/KernelCollections/BootKernelExtensions.kc
cp "${OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}" "$work/vars.fd"
timeout "${TIMEOUT:-180}" qemu-system-x86_64 -machine q35 -accel tcg -cpu "${CPU:-Haswell-noTSX}" -m 2048 -display none -nodefaults -no-reboot \
  -vga std -serial "file:$work/serial.log" \
  -drive if=pflash,format=raw,readonly=on,file="${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}" \
  -drive if=pflash,format=raw,file="$work/vars.fd" \
  -drive if=none,id=d0,format=raw,file="$work/oc.img" -drive if=none,id=d1,format=raw,file="$work/mac.img" \
  -device ide-hd,drive=d0,bus=ide.0,bootindex=0 -device ide-hd,drive=d1,bus=ide.1 ${QEMU_FLAGS:-} || echo "qemu: exit $?"
tr -d '\r' < "$work/serial.log" | grep -a "FAKEBOOT\|OC[A-Z]*:" || { echo "boot.efi's stand-in never ran"; tail -c 600 "$work/serial.log"; exit 1; }
