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
  build -q -p OvmfPkg/OvmfPkgX64.dsc -a X64 -t GCC -b RELEASE -n "$(nproc)" >/dev/null
  cp Build/OvmfX64/RELEASE_GCC/FV/OVMF.fd "$OUT/OVMF.fd"
  cp Build/OvmfX64/RELEASE_GCC/FV/OVMF_CODE.fd "$OUT/OVMF_CODE.fd"
fi
git checkout -q -- .
if [ "${BUILD_BHYVE:-1}" = 1 ]; then
  # bhyve's UEFI firmware, which uvm-vmm (hyperkit/bhyve devices) boots.
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b RELEASE -n "$(nproc)" >/dev/null
  cp Build/BhyveX64/RELEASE_GCC/FV/BHYVE.fd "$OUT/BHYVE.fd"
  # Debug flavour that logs to COM1, to see how far it gets.
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b DEBUG -D DEBUG_ON_SERIAL_PORT -n "$(nproc)" >/dev/null
  cp Build/BhyveX64/DEBUG_GCC/FV/BHYVE.fd "$OUT/BHYVE-debug.fd"
  # Trimmed flavour for fast boots: no PS/2 (hyperkit's 8042 never answers,
  # so the drivers poll to their timeouts), USB, NVMe, SCSI, network, UDF,
  # virtio-fs, logo, shell, TPM measurement or boot menu timeout.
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
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b RELEASE -n "$(nproc)" \
    -D NETWORK_ENABLE=FALSE -D BUILD_SHELL=FALSE \
    --pcd gEfiMdePkgTokenSpaceGuid.PcdPlatformBootTimeOut=0 >/dev/null
  cp Build/BhyveX64/RELEASE_GCC/FV/BHYVE.fd "$OUT/BHYVE-min.fd"
  # The same without the ACPI PM timer and the HPET: time from the TSC, ticks
  # from the local APIC timer (UvmPkg).
  export PACKAGES_PATH=$WORK:$here
  python3 - <<'PY'
p="OvmfPkg/Bhyve/BhyveX64.dsc"; s=open(p).read()
s=s.replace("  TimerLib|OvmfPkg/Library/AcpiTimerLib/BaseAcpiTimerLibBhyve.inf","  TimerLib|UvmPkg/Library/UvmTimerLib/UvmTimerLibBase.inf")
for c in ("DXE_RUNTIME_DRIVER","UEFI_DRIVER","DXE_DRIVER","UEFI_APPLICATION","DXE_CORE"):
    s=s.replace("[LibraryClasses.common.%s]\n"%c,"[LibraryClasses.common.%s]\n  TimerLib|UvmPkg/Library/UvmTimerLib/UvmTimerLibDxe.inf\n"%c,1)
s=s.replace("  PcAtChipsetPkg/HpetTimerDxe/HpetTimerDxe.inf","  OvmfPkg/LocalApicTimerDxe/LocalApicTimerDxe.inf")
s=s.replace("  gEfiMdeModulePkgTokenSpaceGuid.PcdFirmwareVendor|","  gEfiMdePkgTokenSpaceGuid.PcdFSBClock|134217728\n  gEfiMdeModulePkgTokenSpaceGuid.PcdFirmwareVendor|",1)
open(p,"w").write(s)
p="OvmfPkg/Bhyve/BhyveX64.fdf"; s=open(p).read()
s=s.replace("INF  PcAtChipsetPkg/HpetTimerDxe/HpetTimerDxe.inf\n#INF","INF")
open(p,"w").write(s)
PY
  build -q -p OvmfPkg/Bhyve/BhyveX64.dsc -a X64 -t GCC -b RELEASE -n "$(nproc)" \
    -D NETWORK_ENABLE=FALSE -D BUILD_SHELL=FALSE \
    --pcd gEfiMdePkgTokenSpaceGuid.PcdPlatformBootTimeOut=0 >/dev/null
  cp Build/BhyveX64/RELEASE_GCC/FV/BHYVE.fd "$OUT/BHYVE-uvm.fd"
  git checkout -q -- OvmfPkg/Bhyve
fi
clang -target x86_64-unknown-windows -O2 -ffreestanding -fshort-wchar -mno-red-zone -nostdlib \
  -fuse-ld=lld -Wl,-entry:efi_main -Wl,-subsystem:efi_application \
  -o "$OUT/serialtest.efi" "$here/serialtest/serialtest.c"
ls -l "$OUT"/*
