#!/bin/bash
# Build the edk2 virtio drivers we load into firmware we don't control (for
# example Virtualization.framework's EFI on Intel), stock and with our patches.
# Linux (Ubuntu) with gcc, nasm, iasl, uuid-dev, python3, clang, lld.
# Output: $OUT/{stock,patched}/*.efi, $OUT/{serial,slide}test.efi, $OUT/OVMF*.fd,
# $OUT/BHYVE{,-debug,-min}.fd (edk2's bhyve platform) and $OUT/BHYVE-uvm{,-prof}.fd (UvmPkg).
# WORK is the edk2 tree; it is fetched if missing and reused if not.
# BUILD_ONLY=uvm builds just the UvmPkg flavours.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
EDK2_COMMIT=${EDK2_COMMIT:-362814fcbcf89b4915bdecb40920688d80171b22}
OUT=${OUT:-$PWD/fw-out}; mkdir -p "$OUT"/stock "$OUT"/patched
WORK=${WORK:-$PWD/edk2}
JOBS=${JOBS:-$(nproc)}
if [ ! -d "$WORK/.git" ]; then
  git init -q "$WORK"; git -C "$WORK" fetch -q --depth 1 https://github.com/tianocore/edk2.git "$EDK2_COMMIT"
  git -C "$WORK" checkout -q FETCH_HEAD
  git -C "$WORK" submodule update -q --init --depth 1 --recursive
fi
cd "$WORK"
make -s -C BaseTools -j"$(nproc)" >/dev/null
set +u; . ./edksetup.sh >/dev/null; set -u
build_uvm() {
  # Our own platform for uvm-vmm: UvmPkg, next to this script.
  local PACKAGES_PATH=$WORK:$here; export PACKAGES_PATH
  build -q -p UvmPkg/Uvm.dsc -a X64 -t GCC -b RELEASE -n "$JOBS" >/dev/null
  cp Build/Uvm/RELEASE_GCC/FV/UVM.fd "$OUT/BHYVE-uvm.fd"
  cp Build/Uvm/RELEASE_GCC/X64/UvmTest.efi "$OUT/uvmtest.efi"
  build -q -p UvmPkg/Uvm.dsc -a X64 -t GCC -b RELEASE -D PROFILE -n "$JOBS" >/dev/null
  cp Build/UvmProfile/RELEASE_GCC/FV/UVM.fd "$OUT/BHYVE-uvm-prof.fd"
}
if [ "${BUILD_ONLY:-}" = uvm ]; then
  build_uvm
  ls -l "$OUT"/BHYVE-uvm*.fd
  exit
fi
mods=(OvmfPkg/VirtioSerialDxe/VirtioSerial.inf OvmfPkg/Virtio10Dxe/Virtio10.inf
      MdeModulePkg/Universal/Console/TerminalDxe/TerminalDxe.inf)
bld() {
  for m in "${mods[@]}"; do
    build -q -p OvmfPkg/OvmfPkgX64.dsc -a X64 -t GCC -b RELEASE -m "$m" >/dev/null
  done
}
bld
cp Build/OvmfX64/RELEASE_GCC/X64/{VirtioSerialDxe,Virtio10,TerminalDxe}.efi "$OUT/stock/"
for p in "$here"/patches/*.patch; do git apply "$p"; done
bld
cp Build/OvmfX64/RELEASE_GCC/X64/{VirtioSerialDxe,Virtio10,TerminalDxe}.efi "$OUT/patched/"
# Patched driver again, DEBUG, printing its debug messages on the screen
# (UefiDebugLibConOut), for firmware that has no serial port of its own.
python3 - <<'PY'
p = "OvmfPkg/OvmfPkgX64.dsc"; s = open(p).read()
s = s.replace("  OvmfPkg/VirtioSerialDxe/VirtioSerial.inf\n",
  "  OvmfPkg/VirtioSerialDxe/VirtioSerial.inf {\n    <LibraryClasses>\n"
  "      DebugLib|MdePkg/Library/UefiDebugLibConOut/UefiDebugLibConOut.inf\n"
  "    <PcdsFixedAtBuild>\n      gEfiMdePkgTokenSpaceGuid.PcdDebugPrintErrorLevel|0x80000046\n"
  "      gEfiMdePkgTokenSpaceGuid.PcdDebugPropertyMask|0x07\n  }\n", 1)
open(p, "w").write(s)
PY
mkdir -p "$OUT/debug"
build -q -p OvmfPkg/OvmfPkgX64.dsc -a X64 -t GCC -b DEBUG -m OvmfPkg/VirtioSerialDxe/VirtioSerial.inf >/dev/null
cp Build/OvmfX64/DEBUG_GCC/X64/VirtioSerialDxe.efi "$OUT/debug/"
cp "$OUT/patched/"{Virtio10,TerminalDxe}.efi "$OUT/debug/"
git checkout -q -- OvmfPkg/OvmfPkgX64.dsc
if [ "${BUILD_OVMF:-1}" = 1 ]; then
  # Whole OVMF with the patched serial driver, to try as Virtualization.framework's
  # EFI ROM on Intel (-[VZEFIBootLoader _setROMImageURL:]).
  build -q -p OvmfPkg/OvmfPkgX64.dsc -a X64 -t GCC -b RELEASE -n "$JOBS" >/dev/null
  cp Build/OvmfX64/RELEASE_GCC/FV/OVMF.fd "$OUT/OVMF.fd"
  cp Build/OvmfX64/RELEASE_GCC/FV/OVMF_CODE.fd "$OUT/OVMF_CODE.fd"
fi
git checkout -q -- .
if [ "${BUILD_BHYVE:-1}" = 1 ]; then
  # bhyve's UEFI firmware, which uvm-vmm (hyperkit/bhyve devices) boots.
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b RELEASE -n "$JOBS" >/dev/null
  cp Build/BhyveX64/RELEASE_GCC/FV/BHYVE.fd "$OUT/BHYVE.fd"
  # Debug flavour that logs to COM1, to see how far it gets.
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b DEBUG -D DEBUG_ON_SERIAL_PORT -n "$JOBS" >/dev/null
  cp Build/BhyveX64/DEBUG_GCC/FV/BHYVE.fd "$OUT/BHYVE-debug.fd"
  # Trimmed flavour for fast boots: no PS/2 (hyperkit's 8042 never answers,
  # so the drivers poll to their timeouts), USB, NVMe, SCSI, network, UDF,
  # virtio-fs, logo, shell, TPM measurement or boot menu timeout. Without bit 3
  # of PcdDebugPropertyMask, which has release builds too fill all memory that is
  # allocated or freed: boot.efi frees 195 MB, and each new page is a VM exit.
  # Its memory volumes sit at 1 GB, not 8 MB, where they are in the way of 10 of
  # the 256 addresses boot.efi may pick for the kernel (slidetest); so this one
  # needs more than 1 GB of RAM.
  python3 - <<'PY'
p = "OvmfPkg/Bhyve/BhyveX64.fdf"; s = open(p).read()
drop = ["Ps2KeyboardDxe", "Ps2MouseDxe", "UdfDxe", "VirtioFsDxe", "LogoDxe", "UhciDxe", "EhciDxe",
        "XhciDxe", "UsbBusDxe", "UsbKbDxe", "UsbMassStorageDxe", "NvmExpressDxe", "VirtioScsi",
        "ScsiBusDxe", "ScsiDiskDxe", "RamDiskDxe", "EbcDxe", "VirtioGpu", "TdTcg2Dxe",
        "SmbiosMeasurementDxe", "VirtHstiDxe", "VirtioInput"]
out = []
for line in s.splitlines(keepends=True):
    t = line.strip()
    if t.startswith("INF") and any(t.endswith("/" + d + ".inf") for d in drop):
        continue
    out.append(line)
open(p, "w").write("".join(out))
PY
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b RELEASE -n "$JOBS" \
    -D NETWORK_ENABLE=FALSE -D BUILD_SHELL=FALSE -D MEMFD_BASE_ADDRESS=0x40000000 \
    --pcd gEfiMdePkgTokenSpaceGuid.PcdPlatformBootTimeOut=0 \
    --pcd gEfiMdePkgTokenSpaceGuid.PcdDebugPropertyMask=0x27 >/dev/null
  cp Build/BhyveX64/RELEASE_GCC/FV/BHYVE.fd "$OUT/BHYVE-min.fd"
  git checkout -q -- OvmfPkg/Bhyve/BhyveX64.fdf
  build_uvm
fi
for t in serialtest slidetest; do
  clang -target x86_64-unknown-windows -O2 -ffreestanding -fshort-wchar -mno-red-zone -nostdlib \
    -fuse-ld=lld -Wl,-entry:efi_main -Wl,-subsystem:efi_application \
    -o "$OUT/$t.efi" "$here/$t/$t.c"
done
ls -l "$OUT"/*
