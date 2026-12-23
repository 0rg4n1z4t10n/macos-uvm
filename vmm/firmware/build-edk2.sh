#!/bin/bash
# Build the edk2 virtio drivers we load into firmware we don't control (for
# example Virtualization.framework's EFI on Intel), stock and with our patches.
# Linux (Ubuntu) with gcc, nasm, iasl, uuid-dev, python3, clang, lld.
# Output: $OUT/{stock,patched}/*.efi, $OUT/serialtest.efi, $OUT/OVMF*.fd and $OUT/BHYVE.fd
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
EDK2_COMMIT=${EDK2_COMMIT:-362814fcbcf89b4915bdecb40920688d80171b22}
OUT=${OUT:-$PWD/fw-out}; mkdir -p "$OUT"/stock "$OUT"/patched
WORK=${WORK:-$PWD/edk2}
if [ ! -d "$WORK/.git" ]; then
  git init -q "$WORK"; git -C "$WORK" fetch -q --depth 1 https://github.com/tianocore/edk2.git "$EDK2_COMMIT"
  git -C "$WORK" checkout -q FETCH_HEAD
  git -C "$WORK" submodule update -q --init --depth 1 --recursive
fi
cd "$WORK"
make -s -C BaseTools -j"$(nproc)" >/dev/null
set +u; . ./edksetup.sh >/dev/null; set -u
mods=(OvmfPkg/VirtioSerialDxe/VirtioSerial.inf OvmfPkg/Virtio10Dxe/Virtio10.inf
      MdeModulePkg/Universal/Console/TerminalDxe/TerminalDxe.inf)
bld() {
  for m in "${mods[@]}"; do
    build -q -p OvmfPkg/OvmfPkgX64.dsc -a X64 -t GCC -b RELEASE -m "$m" >/dev/null
  done
}
bld
cp Build/OvmfX64/RELEASE_GCC/X64/{VirtioSerialDxe,Virtio10,TerminalDxe}.efi "$OUT/stock/"
git apply "$here"/patches/*.patch
bld
cp Build/OvmfX64/RELEASE_GCC/X64/{VirtioSerialDxe,Virtio10,TerminalDxe}.efi "$OUT/patched/"
if [ "${BUILD_OVMF:-1}" = 1 ]; then
  # Whole OVMF with the patched serial driver, to try as Virtualization.framework's
  # EFI ROM on Intel (-[VZEFIBootLoader _setROMImageURL:]).
  build -q -p OvmfPkg/OvmfPkgX64.dsc -a X64 -t GCC -b RELEASE -n "$(nproc)" >/dev/null
  cp Build/OvmfX64/RELEASE_GCC/FV/OVMF.fd "$OUT/OVMF.fd"
  cp Build/OvmfX64/RELEASE_GCC/FV/OVMF_CODE.fd "$OUT/OVMF_CODE.fd"
fi
git checkout -q -- .
if [ "${BUILD_BHYVE:-1}" = 1 ]; then
  # bhyve's UEFI firmware, which uvm-vmm (hyperkit/bhyve devices) boots.
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b RELEASE -n "$(nproc)" >/dev/null
  cp Build/BhyveX64/RELEASE_GCC/FV/BHYVE.fd "$OUT/BHYVE.fd"
fi
clang -target x86_64-unknown-windows -O2 -ffreestanding -fshort-wchar -mno-red-zone -nostdlib \
  -fuse-ld=lld -Wl,-entry:efi_main -Wl,-subsystem:efi_application \
  -o "$OUT/serialtest.efi" "$here/serialtest/serialtest.c"
ls -l "$OUT"/*
