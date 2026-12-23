#!/bin/bash
# VirtioSerialDxe from the commits of our edk2 fork, one folder per variant,
# for vmm/ci/vz-serial.sh. VARIANTS is "name=commit[:debug] ...".
# Output: $OUT/<name>/{VirtioSerialDxe,Virtio10,TerminalDxe}.efi, $OUT/serialtest.efi
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
REPO=${EDK2_REPO:-https://github.com/0rg4n1z4t10n/edk2}
OUT=${OUT:-$PWD/fw-variants}; mkdir -p "$OUT"
WORK=${WORK:-$PWD/edk2-fork}
read -ra list <<< "${VARIANTS:?}"
if [ ! -d "$WORK/.git" ]; then
  git init -q "$WORK"
  commits=$(for v in "${list[@]}"; do c=${v#*=}; echo "${c%%:*}"; done | sort -u)
  git -C "$WORK" fetch -q --depth 1 "$REPO" $commits
fi
cd "$WORK"
first=${list[0]#*=}; git checkout -q "${first%%:*}"
git submodule update -q --init --depth 1 --recursive
make -s -C BaseTools -j"$(nproc)" >/dev/null
set +u; . ./edksetup.sh >/dev/null; set -u
debug_dsc() {
  python3 - <<'PY'
p = "OvmfPkg/OvmfPkgX64.dsc"; s = open(p).read()
s = s.replace("  OvmfPkg/VirtioSerialDxe/VirtioSerial.inf\n",
  "  OvmfPkg/VirtioSerialDxe/VirtioSerial.inf {\n    <LibraryClasses>\n"
  "      DebugLib|MdePkg/Library/UefiDebugLibConOut/UefiDebugLibConOut.inf\n"
  "    <PcdsFixedAtBuild>\n      gEfiMdePkgTokenSpaceGuid.PcdDebugPrintErrorLevel|0x80000046\n"
  "      gEfiMdePkgTokenSpaceGuid.PcdDebugPropertyMask|0x07\n  }\n", 1)
open(p, "w").write(s)
PY
}
for v in "${list[@]}"; do
  name=${v%%=*}; spec=${v#*=}; commit=${spec%%:*}; kind=RELEASE
  [ "$spec" != "$commit" ] && kind=DEBUG
  git checkout -q -f "$commit"
  [ $kind = DEBUG ] && debug_dsc
  mkdir -p "$OUT/$name"
  for m in OvmfPkg/VirtioSerialDxe/VirtioSerial.inf OvmfPkg/Virtio10Dxe/Virtio10.inf \
           MdeModulePkg/Universal/Console/TerminalDxe/TerminalDxe.inf; do
    build -q -p OvmfPkg/OvmfPkgX64.dsc -a X64 -t GCC -b $kind -m "$m" >/dev/null
  done
  cp Build/OvmfX64/${kind}_GCC/X64/{VirtioSerialDxe,Virtio10,TerminalDxe}.efi "$OUT/$name/"
  echo "$name: $(git log -1 --format='%h %s')" | tee "$OUT/$name/commit.txt"
  git checkout -q -- .
done
clang -target x86_64-unknown-windows -O2 -ffreestanding -fshort-wchar -mno-red-zone -nostdlib \
  -fuse-ld=lld -Wl,-entry:efi_main -Wl,-subsystem:efi_application \
  -o "$OUT/serialtest.efi" "$here/serialtest/serialtest.c"
ls -l "$OUT"/*
