#!/bin/bash
# Build OpenCore.efi and OpenRuntime.efi from acidanthera's sources with our
# patches (patches/), on Linux with clang, lld, llvm, nasm, iasl, uuid-dev, python3.
# About two minutes with the downloads.
# Usage: [OUT=DIR] [WORK=DIR] [TREE=OSX-KVM/OpenCore] [TARGET=RELEASE] [PATCHES=0] [TEST=1] build.sh
# Output: $OUT/OpenCore.efi, $OUT/OpenRuntime.efi, $OUT/ocvalidate and, with TREE,
# $OUT/OpenCore/ (that tree with our two files), so OSXKVM=$OUT works for vm-up.sh.
# TEST=1 also runs kcopen and, with TREE and qemu installed, qemutest.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OC_COMMIT=${OC_COMMIT:-5a5b1c948ce4aea29d4f0c5c2e1ba1ce0da26047}
AUDK_COMMIT=${AUDK_COMMIT:-f6faced30797bfc4278f86d4b56b915b16176176}
OUT=${OUT:-$PWD/oc-out} WORK=${WORK:-$PWD/oc-work} TARGET=${TARGET:-RELEASE} JOBS=${JOBS:-4}
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)

fetch() {  # DIR URL COMMIT
  git init -q "$1"
  git -C "$1" fetch -q --depth 1 "$2" "$3"
  git -C "$1" checkout -q FETCH_HEAD
}
if [ ! -f "$WORK/ready" ]; then
  mkdir "$WORK"
  fetch "$WORK/audk" https://github.com/acidanthera/audk "$AUDK_COMMIT"
  fetch "$WORK/ocpkg" https://github.com/acidanthera/OpenCorePkg "$OC_COMMIT"
  cd "$WORK/audk"
  git submodule -q update --init --depth 1 --jobs 4 CryptoPkg/Library/OpensslLib/openssl \
    CryptoPkg/Library/MbedTlsLib/mbedtls MdeModulePkg/Universal/RegularExpressionDxe/oniguruma \
    MdeModulePkg/Library/BrotliCustomDecompressLib/brotli BaseTools/Source/C/BrotliCompress/brotli \
    MdePkg/Library/BaseFdtLib/libfdt MdePkg/Library/MipiSysTLib/mipisyst SecurityPkg/DeviceSecurity/SpdmLib/libspdm \
    RedfishPkg/Library/JsonLib/jansson UnitTestFrameworkPkg/Library/CmockaLib/cmocka \
    UnitTestFrameworkPkg/Library/GoogleTestLib/googletest UnitTestFrameworkPkg/Library/SubhookLib/subhook
  for p in ../ocpkg/Patches/*; do git apply --ignore-whitespace "$p"; done
  rmdir OpenCorePkg
  ln -s ../ocpkg OpenCorePkg
  [ "${PATCHES:-1}" = 0 ] || for p in "$here"/patches/*.patch; do git -C ../ocpkg apply "$p"; done
  make -s -C BaseTools -j"$JOBS" > ../basetools.log 2>&1
  touch "$WORK/ready"
fi
WORK=$(cd "$WORK" && pwd)
cd "$WORK/audk"
set +u; . ./edksetup.sh >/dev/null; set -u
for m in Application/OpenCore/OpenCore.inf Platform/OpenRuntime/OpenRuntime.inf; do
  build -q -n "$JOBS" -a X64 -b "$TARGET" -t CLANGPDB -p OpenCorePkg/OpenCorePkg.dsc -m "OpenCorePkg/$m" > "$WORK/build.log" 2>&1 ||
    { tail -40 "$WORK/build.log"; exit 1; }
done
cp "Build/OpenCorePkg/${TARGET}_CLANGPDB/X64/"{OpenCore,OpenRuntime}.efi "$OUT/"
export UDK_PATH=$WORK/audk
make -s -C ../ocpkg/Utilities/ocvalidate -j"$JOBS" > "$WORK/ocvalidate.log" 2>&1
cp ../ocpkg/Utilities/ocvalidate/ocvalidate "$OUT/"
if [ -n "${TREE:-}" ]; then
  mkdir -p "$OUT/OpenCore"
  cp -r "$TREE/EFI" "$TREE/config.plist" "$OUT/OpenCore/"
  cp "$OUT/OpenCore.efi" "$OUT/OpenCore/EFI/OC/"
  cp "$OUT/OpenRuntime.efi" "$OUT/OpenCore/EFI/OC/Drivers/"
fi
if [ -n "${TEST:-}" ]; then
  mkdir -p ../ocpkg/Utilities/KcOpen
  cp "$here"/kcopen/* ../ocpkg/Utilities/KcOpen/
  make -s -C ../ocpkg/Utilities/KcOpen -j"$JOBS" > "$WORK/kcopen.log" 2>&1
  t=$(mktemp -d "$WORK/test.XXXX")
  python3 "$here/kcopen/fake-kc.py" "$t/fake.kc"
  python3 "$here/../ci/mkopencore.py" "${TREE:?TEST needs TREE}" "$t/default" > /dev/null
  python3 "$here/../ci/mkopencore.py" "$OUT/OpenCore" "$t/minimal" --minimal --memory-mb 2048 --boot-args serial=3 > /dev/null
  ../ocpkg/Utilities/KcOpen/KcOpen "$t/default/EFI/OC" "$t/fake.kc" read 2>/dev/null | grep open:
  ../ocpkg/Utilities/KcOpen/KcOpen "$t/minimal/EFI/OC" "$t/fake.kc" leave 2>/dev/null | grep open:
  if command -v qemu-system-x86_64 >/dev/null; then EDK2=$WORK/audk "$here/qemutest/qemutest.sh" "$t/minimal" "$t/qemu"; fi
fi
ls -l "$OUT"
