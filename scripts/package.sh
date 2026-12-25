#!/bin/bash
# Builds dist/macos-uvm-<version>.pkg on macOS: universal (Apple silicon and Intel) uvm,
# uvm-agent and uvm-runner, plus the Intel VMM (uvm-vmm, uvm-vmm-core, bhyve UEFI and an
# OpenCore image) when vmm/hv exists.
#   FW_DIR  folder with BHYVE.fd (and licenses/) from vmm/firmware/build-edk2.sh
#   OSXKVM  OSX-KVM checkout whose OpenCore tree goes into opencore.img
#   UVM_REQUIRE_VMM=1  fail instead of leaving the VMM out when one of those is missing
#   ARM64_PARTS  folder from the Apple silicon branch's `arm64-boot-test/build.sh parts DIR`: uvm-start for Apple
#                silicon and what it needs beside it, placed in libexec/macos-uvm/arm64
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(tr -d ' \n' < VERSION)
echo "let uvmVersion = \"$VERSION\"" > Sources/uvm/Version.swift

ROOT=$(mktemp -d)
WORK=$(mktemp -d)
trap 'rm -rf "$ROOT" "$WORK"' EXIT
BIN_DIR="$ROOT/usr/local/bin"
LIBEXEC="$ROOT/usr/local/libexec/macos-uvm"
SHARE="$ROOT/usr/local/share/macos-uvm"
mkdir -p "$BIN_DIR" "$LIBEXEC" "$SHARE/runner/guest" "$SHARE/licenses"

for arch in arm64 x86_64; do
  swift build -c release --arch "$arch" --product uvm
  swift build -c release --arch "$arch" --product uvm-agent
  bin=$(swift build -c release --arch "$arch" --show-bin-path)
  cp "$bin/uvm" "$WORK/uvm-$arch"
  cp "$bin/uvm-agent" "$WORK/uvm-agent-$arch"
done
lipo -create -output "$BIN_DIR/uvm" "$WORK/uvm-arm64" "$WORK/uvm-x86_64"
lipo -create -output "$LIBEXEC/uvm-agent" "$WORK/uvm-agent-arm64" "$WORK/uvm-agent-x86_64"
codesign --force --sign - --entitlements Resources/uvm.entitlements "$BIN_DIR/uvm"
codesign --force --sign - "$LIBEXEC/uvm-agent"

if [ -f runner/go.mod ]; then
  for arch in arm64 amd64; do
    (cd runner && GOOS=darwin GOARCH=$arch CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -X main.version=$VERSION" -o "$WORK/uvm-runner-$arch" ./cmd/uvm-runner)
  done
  lipo -create -output "$BIN_DIR/uvm-runner" "$WORK/uvm-runner-arm64" "$WORK/uvm-runner-amd64"
  codesign --force --sign - "$BIN_DIR/uvm-runner"
fi

# Intel VMM. uvm finds uvm-vmm in libexec/macos-uvm and runs amd64 images with it.
vmm_missing=""
[ -d vmm/hv ] || vmm_missing="vmm/hv"
[ -n "${FW_DIR:-}" ] && [ -f "${FW_DIR}/BHYVE.fd" ] || vmm_missing="$vmm_missing FW_DIR/BHYVE.fd"
[ -n "${OSXKVM:-}" ] && [ -d "${OSXKVM}/OpenCore/EFI" ] || vmm_missing="$vmm_missing OSXKVM/OpenCore"
if [ -z "$vmm_missing" ]; then
  make -C vmm/hv -j"$(sysctl -n hw.ncpu)" ARCH=x86_64 VERSION="$VERSION" > "$WORK/vmm-make.log" 2>&1 \
    || { grep -E -A3 "error" "$WORK/vmm-make.log" | head -60; exit 1; }
  cp vmm/hv/build/uvm-vmm vmm/hv/build/uvm-vmm-core "$LIBEXEC/"
  codesign --force --sign - "$LIBEXEC/uvm-vmm"
  codesign --force --sign - --entitlements vmm/hv/uvm-vmm.entitlements "$LIBEXEC/uvm-vmm-core"
  mkdir -p "$LIBEXEC/firmware"
  cp "$FW_DIR/BHYVE.fd" "$LIBEXEC/firmware/BHYVE.fd"
  # OpenCore images with placeholder memory sizes; uvm writes the VM's size into a clone at start.
  # opencore-recovery.img boots the recovery base with SIP off (csr 0xFEF), as vmm/ci/vm-up.sh does.
  make_oc() {
    local name=$1; shift
    python3 vmm/ci/mkopencore.py "$OSXKVM/OpenCore" "$WORK/oc-$name" --memory-template --boot-args "serial=3" --log "" "$@"
    python3 scripts/opencore-prune.py "$WORK/oc-$name"
    # hdiutil sometimes fails on CI runners with "Resource busy"; try again.
    for try in 1 2 3; do
      rm -f "$WORK/$name.cdr"
      hdiutil create -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD -format UDTO \
        -srcfolder "$WORK/oc-$name" "$WORK/$name" && break
      [ "$try" = 3 ] && { echo "hdiutil could not make $name.img" >&2; exit 1; }
      sleep 5
    done
    mv "$WORK/$name.cdr" "$LIBEXEC/$name.img"
    [ "$(grep -c '<integer>999999</integer>' "$LIBEXEC/$name.img")" -ge 1 ] || { echo "$name.img has no memory placeholders" >&2; exit 1; }
  }
  make_oc opencore
  make_oc opencore-recovery --csr 0xFEF
  mkdir -p "$LIBEXEC/recovery"
  install -m 755 vmm/recovery/*.sh vmm/recovery/*.py vmm/recovery/*.pl "$LIBEXEC/recovery/"
  # Direct kernel boot: uvm-start (with direct-boot.sh and its kext list beside it), and the tree mkbase.sh runs to make
  # a base, its programs built here so that a user's Mac needs no compiler, make or python3.
  clang -O2 -arch x86_64 -o "$LIBEXEC/uvm-start" vmm/tools/uvm-start.c
  codesign --force --sign - "$LIBEXEC/uvm-start"
  install -m 755 vmm/ci/direct-boot.sh vmm/ci/stopvmm.sh "$LIBEXEC/"
  mkdir -p "$LIBEXEC/vmm"
  tar -C vmm --exclude 'build' --exclude '__pycache__' --exclude '*.log' -cf - ci recovery hostbase guest | tar -C "$LIBEXEC/vmm" -xf -
  make -s -C "$LIBEXEC/vmm/guest" > "$WORK/guest-make.log" 2>&1 || { tail -30 "$WORK/guest-make.log"; exit 1; }
  make -s -C "$LIBEXEC/vmm/hostbase" > "$WORK/hostbase-make.log" 2>&1 || { tail -30 "$WORK/hostbase-make.log"; exit 1; }
  clang -O2 -arch x86_64 -o "$LIBEXEC/apfs-volumes" tools/apfs-volumes.c -framework CoreFoundation
  codesign --force --sign - "$LIBEXEC/apfs-volumes"
  install -m 644 vmm/kernel/sets/product.txt "$LIBEXEC/kexts.txt"
  clang -O2 -arch x86_64 -o "$LIBEXEC/smc-osk" vmm/tools/smc-osk.c -framework IOKit
  codesign --force --sign - "$LIBEXEC/smc-osk"
  cp vmm/hv/LICENSE.hyperkit "$SHARE/licenses/hyperkit.txt"
  [ -d "$FW_DIR/licenses" ] && cp "$FW_DIR"/licenses/* "$SHARE/licenses/"
elif [ "${UVM_REQUIRE_VMM:-0}" = 1 ]; then
  echo "missing for the Intel VMM:$vmm_missing" >&2; exit 1
else
  echo "leaving the Intel VMM out (missing:$vmm_missing)"
fi

# Apple silicon's uvm-start, its helpers and the programs that go into its base. The four guest programs keep the
# signatures they were built with: their hashes are in each base's trust cache, and a new signature makes the next
# `uvm-start --make-base` make the base anew.
if [ -n "${ARM64_PARTS:-}" ]; then
  arm64_guest="uvm-init uvm-net uvm-window uvm-where"
  arm64_host="uvm-start uvm-base-key hostfs gvproxy"
  for f in $arm64_host $arm64_guest; do
    [ -f "$ARM64_PARTS/$f" ] || { echo "ARM64_PARTS has no $f" >&2; exit 1; }
  done
  mkdir -p "$LIBEXEC/arm64"
  for f in $arm64_host $arm64_guest; do cp -p "$ARM64_PARTS/$f" "$LIBEXEC/arm64/$f"; done
  codesign --force --sign - --options runtime --identifier uvm-start --entitlements vmm/hv/uvm-vmm.entitlements "$LIBEXEC/arm64/uvm-start"
  for f in uvm-base-key hostfs gvproxy; do codesign --force --sign - --options runtime "$LIBEXEC/arm64/$f"; done
  for f in $arm64_guest; do
    cmp -s "$ARM64_PARTS/$f" "$LIBEXEC/arm64/$f" || { echo "arm64/$f changed while packaging" >&2; exit 1; }
    codesign --verify "$LIBEXEC/arm64/$f" || { echo "arm64/$f has no valid signature" >&2; exit 1; }
  done
  lipo "$LIBEXEC/arm64/uvm-start" -verify_arch arm64 || { echo "arm64/uvm-start is not an arm64 program" >&2; exit 1; }
  codesign --display --entitlements - "$LIBEXEC/arm64/uvm-start" 2>&1 | grep -q com.apple.security.hypervisor \
    || { echo "arm64/uvm-start is missing the hypervisor entitlement" >&2; exit 1; }
  for l in pci gvproxy; do
    [ -f "$ARM64_PARTS/licenses/$l.txt" ] || { echo "ARM64_PARTS has no licenses/$l.txt" >&2; exit 1; }
  done
  cp "$ARM64_PARTS/licenses/pci.txt" "$SHARE/licenses/arm64-pci.txt"
  cp "$ARM64_PARTS/licenses/gvproxy.txt" "$SHARE/licenses/gvproxy.txt"
fi

# Example manifests, the runner's guest script (examples/runner refers to it
# as ../../runner/guest/install-runner.sh) and the benchmark, for `uvm build
# --example NAME` and `uvm bench`.
cp -R examples "$SHARE/examples"
cp scripts/bench.sh "$SHARE/bench.sh"
[ -f runner/guest/install-runner.sh ] && cp runner/guest/install-runner.sh "$SHARE/runner/guest/"
cp packaging/licenses/* "$SHARE/licenses/"
for dep in swift-argument-parser:LICENSE.txt swift-crypto:LICENSE.txt swift-asn1:LICENSE.txt Yams:LICENSE; do
  f=".build/checkouts/${dep%%:*}/${dep##*:}"
  [ -f "$f" ] && cp "$f" "$SHARE/licenses/${dep%%:*}.txt"
done
chmod -R a+rX "$SHARE" "$LIBEXEC"

ENTITLEMENTS=$(codesign --display --entitlements - "$BIN_DIR/uvm" 2>&1)
case "$ENTITLEMENTS" in *com.apple.security.virtualization*) ;; *) echo "uvm is missing the virtualization entitlement" >&2; exit 1 ;; esac
for f in "$BIN_DIR/uvm" "$LIBEXEC/uvm-agent"; do
  lipo "$f" -verify_arch arm64 x86_64 || { echo "$f is not universal" >&2; exit 1; }
done
"$BIN_DIR/uvm" --version
"$BIN_DIR/uvm" backends
if [ -f "$LIBEXEC/uvm-vmm-core" ]; then
  codesign --display --entitlements - "$LIBEXEC/uvm-vmm-core" 2>&1 | grep -q com.apple.security.hypervisor \
    || { echo "uvm-vmm-core is missing the hypervisor entitlement" >&2; exit 1; }
fi

# The release is public: nothing from Apple may ship (Recovery, kernels, boot.efi, Apple kexts or
# Apple-signed programs). opencore.img holds only acidanthera's OpenCore, Lilu and VirtualSMC.
for oc in "$WORK"/oc-*; do
  [ -d "$oc" ] || continue
  found=$(cd "$oc" && find . -type f | sed 's|^\./||' | grep -Ev '^EFI/OC/Kexts/(Lilu|VirtualSMC)\.kext/' | LC_ALL=C sort | tr '\n' ' ')
  want="EFI/BOOT/BOOTx64.efi EFI/OC/ACPI/SSDT-EC.aml EFI/OC/Drivers/OpenHfsPlus.efi EFI/OC/Drivers/OpenRuntime.efi EFI/OC/Drivers/ResetNvramEntry.efi EFI/OC/Drivers/ToggleSipEntry.efi EFI/OC/OpenCore.efi EFI/OC/config.plist "
  [ "$found" = "$want" ] || { echo "$(basename "$oc") would hold unexpected files: $found" >&2; exit 1; }
  for plist in $(find "$oc" -name Info.plist); do
    id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$plist")
    case "$id" in as.vit9696.*) ;; *) echo "unexpected kext $id in $(basename "$oc")" >&2; exit 1 ;; esac
  done
done
if find "$ROOT" "$WORK"/oc-* \( -iname 'boot.efi' -o -iname '*kernelcache*' -o -iname 'prelinkedkernel' -o -iname 'BaseSystem*' \
     -o -iname '*.chunklist' -o -iname '*.dmg' -o -iname 'kernel' -o -iname '*.ipsw' \) 2>/dev/null | grep .; then
  echo "Apple files in the payload" >&2; exit 1
fi
while IFS= read -r f; do
  if file "$f" | grep -q Mach-O && codesign -dvv "$f" 2>&1 | grep -q "Authority=Software Signing"; then
    echo "Apple-signed program in the payload: $f" >&2; exit 1
  fi
done < <(find "$ROOT" -type f)
find "$ROOT" -type f | sed "s|^$ROOT/||" | sort

mkdir -p dist
pkgbuild --root "$ROOT" --identifier dev.uvm.macos-uvm --version "$VERSION" --install-location / dist/component.pkg
productbuild --synthesize --package dist/component.pkg dist/distribution.xml
# Native on both kinds of Mac, so Installer doesn't ask for Rosetta.
python3 - dist/distribution.xml <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
if "hostArchitectures" not in s:
    if "<options " in s:
        s = s.replace("<options ", '<options hostArchitectures="x86_64,arm64" ', 1)
    else:
        s = re.sub(r"(<installer-gui-script[^>]*>)", r'\1\n    <options hostArchitectures="x86_64,arm64"/>', s, count=1)
open(p, "w").write(s)
PY
productbuild --distribution dist/distribution.xml --package-path dist "dist/macos-uvm-$VERSION.pkg"
rm dist/component.pkg dist/distribution.xml
payload=$(pkgutil --payload-files "dist/macos-uvm-$VERSION.pkg")
need="usr/local/bin/uvm usr/local/libexec/macos-uvm/uvm-agent usr/local/share/macos-uvm/bench.sh
usr/local/share/macos-uvm/examples/minimal/uvm.yaml usr/local/share/macos-uvm/runner/guest/install-runner.sh
usr/local/share/macos-uvm/licenses/NOTICE.md"
[ -f "$LIBEXEC/uvm-vmm" ] && need="$need usr/local/libexec/macos-uvm/uvm-vmm usr/local/libexec/macos-uvm/uvm-vmm-core
usr/local/libexec/macos-uvm/firmware/BHYVE.fd usr/local/libexec/macos-uvm/opencore.img usr/local/share/macos-uvm/licenses/hyperkit.txt
usr/local/libexec/macos-uvm/opencore-recovery.img usr/local/libexec/macos-uvm/recovery/mkrecovery.sh
usr/local/libexec/macos-uvm/uvm-start usr/local/libexec/macos-uvm/direct-boot.sh usr/local/libexec/macos-uvm/vmm/ci/mkbase.sh"
[ -f "$LIBEXEC/arm64/uvm-start" ] && need="$need usr/local/libexec/macos-uvm/arm64/uvm-start usr/local/libexec/macos-uvm/arm64/uvm-base-key
usr/local/libexec/macos-uvm/arm64/hostfs usr/local/libexec/macos-uvm/arm64/gvproxy usr/local/libexec/macos-uvm/arm64/uvm-init
usr/local/libexec/macos-uvm/arm64/uvm-net usr/local/libexec/macos-uvm/arm64/uvm-window usr/local/libexec/macos-uvm/arm64/uvm-where"
for f in $need; do
  grep -q "$f" <<< "$payload" || { echo "PKG is missing $f" >&2; exit 1; }
done
echo "dist/macos-uvm-$VERSION.pkg"
