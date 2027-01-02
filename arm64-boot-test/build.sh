#!/bin/bash
# Builds build/uvm-boot-test, the app and the DMG; "build.sh tool" builds only the first, and "build.sh parts DIR" what the uvm
# tool needs on Apple silicon: uvm-start with its helpers and licences (docs/apple-silicon/uvm-tool.md). Needs an Apple silicon SDK of macOS 15 or later,
# or Linux with clang, zig 0.15.2 and python3 (linux/README.md).
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${VERSION:-0.0.1}
# PREVIEW=1 makes the app of a release: with a name of its own and without the remote session.
name="macOS Boot Test" file=macos-boot-test
[ -z "${PREVIEW:-}" ] || { name="uvm Preview"; file=macos-uvm-apple-silicon-preview; export NO_REMOTE=1; }
volume="$name $VERSION"
out=build; rm -rf $out; mkdir -p $out
[ -n "${PREVIEW:-}" ] || LAB=1
mac=1; [ "$(uname -s)" = Darwin ] || { mac=; . linux/setup.sh; linux/check/lazy.sh; }
arch=arm64; [ "${1:-}" = tool ] && [ -n "$mac" ] && arch=$(uname -m)
flags=(-arch "$arch" -mmacosx-version-min=15.0 -DUVM_VIRTIO_MODERN -Ipci -I$out -I../vmm/hv/src/include "-DLIST_CODE=\"$(src/list-code.sh)\"" -O2 -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -DVERSION="\"$VERSION\"" ${PREVIEW:+-DPREVIEW})
# The names of macOS 11's drivers and of the parts to fetch, as text in the program.
for f in old/fetch/*.txt; do echo "{\"$(basename "$f")\","; sed 's/.*/"&\\n"/' "$f"; echo '},'; done > $out/old-lists.inc
# What runs inside of a full system's VMs, as text in the program.
{ echo 'one_app() {'; for f in full/quick-login.sh full/one-app/*.sh full/one-app/*.txt; do echo "cat > ${f##*/} << 'END OF FILE'"; cat "$f"; echo 'END OF FILE'; done; echo '}'; cat full/inside.sh; } |
  sed 's/\\/\\\\/g; s/"/\\"/g; s/.*/"&\\n"/' > $out/full-inside.inc
for f in full/in-recovery/*.{sh,txt,plist}; do echo "{\"${f##*/}\","; sed 's/\\/\\\\/g; s/"/\\"/g; s/.*/"&\\n"/' "$f"; echo '},'; done > $out/quick.inc
sed '1,3d; s/\\/\\\\/g; s/"/\\"/g; s/.*/"&\\n"/' guest/bundled.txt > $out/bundled.inc
sed '1,2d; s/\\/\\\\/g; s/"/\\"/g; s/.*/"&\\n"/' guest/bundled-recovery.txt > $out/bundled-recovery.inc
sed 's/\\/\\\\/g; s/"/\\"/g; s/.*/"&\\n"/' releases.json > $out/releases.inc
for f in old/fetch/pieces-1*.txt; do v=${f##*pieces-}; echo "@\"${v%.txt}\","; done > $out/old-plans.inc
src=(src/main.m src/stamp.c src/use.c src/base.m src/image.m src/fetch.m src/releases.m old/card.c old/lift.c old/corners.c old/place.c old/tree.c old/own_tree.c old/fetch/old.m old/fetch/join.c old/fetch/lzvn.c old/fetch/udif.c src/pieces.c src/dt.c src/own.c src/rules.c src/shorten.c ../vmm/hv/src/lib/firmware/kctrim.c)
# An Intel Mac can only unpack and place the kernel, for the check under emulation.
[ "$arch" = arm64 ] && src+=(full/full.m full/tests.m full/quick.m full/disk.c full/words.c old/machine.c old/chip.c old/port.c src/start.m src/devices.m src/vmm.c src/ask.c src/bridge.c pci/*.c ../vmm/hv/src/lib/{block_if,block_cow,block_map,first_write,md5c,pci_virtio_block}.c ../vmm/hv/src/lib/virtio_ring.c ../vmm/hv/src/modern/virtio_modern.c ../vmm/hv/src/lib/pci_virtio_sock.c src/probe.c src/decode.c src/aes.c src/probe_guest.S gfx/gfx.m gfx/plain.m window/host.m -framework AppKit -framework QuartzCore -framework IOSurface -framework Metal -framework ParavirtualizedGraphics -framework Hypervisor -framework Virtualization)
[ "$arch" = arm64 ] && [ -z "${PREVIEW:-}" ] && src+=(src/remote.m ${LAB:+src/lab.c src/lab-count.c src/awake.m} -framework IOKit) && flags+=(${LAB:+-DLAB})
clang "${flags[@]}" -fobjc-arc -o $out/uvm-boot-test "${src[@]}" -framework Foundation -lcompression
codesign -s - --force --options runtime --entitlements app/entitlements.plist $out/uvm-boot-test
if [ -n "$mac" ]; then swiftc -O -target "$arch-apple-macos15.0" -o $out/uvm-base-key src/basekey.swift
else linux/parts.sh $out "$(sha256sum < src/basekey.swift | cut -c1-16)" uvm-base-key; fi
[ "$arch" = arm64 ] && clang "${flags[@]}" -o $out/uvm-old-lift old/lift.c old/lift_main.c && clang "${flags[@]}" -o $out/uvm-caches old/caches.c && clang "${flags[@]}" -o $out/uvm-old-corners old/corners.c old/corners_main.c
[ "${1:-}" = tool ] && exit
if [ "${1:-}" = parts ]; then
  to=${2:?the folder for the parts}; mkdir -p "$to/licenses"; to=$(cd "$to" && pwd)
  cp $out/uvm-boot-test "$to/uvm-start"
  cp $out/uvm-base-key "$to/"
  NO_REMOTE=1 NO_TICKET=1 guest/build.sh "$to" arm64
  guest/gvproxy.sh "$to" "$to/licenses/gvproxy.txt"
  codesign -s - --force --options runtime "$to/gvproxy"
  codesign -s - --force --options runtime "$to/uvm-base-key"
  codesign -s - --force --options runtime --identifier uvm-start --entitlements app/entitlements.plist "$to/uvm-start"
  cp pci/LICENSES.txt "$to/licenses/pci.txt"
  ls -l "$to"
  exit
fi
app="$out/dmg/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
sed -e "s/@DOWNLOAD@/${DOWNLOAD:-About 1.7 GB}/" -e "s/@DISK@/${DISK:-About 5.5 GB}/" -e "s/@SAFARI@/${SAFARI:-7.9 GB}/" -e "s/@VERSION@/$VERSION/g" -e "s/macOS Boot Test/$name/g" app/App.m > $out/App.m
clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall ${PREVIEW:+-DPREVIEW} ${LAB:+-DLAB} -Isrc -Iapp -o "$app/Contents/MacOS/BootTest" $out/App.m app/tests-window.m src/releases.m src/stamp.c -I$out -framework AppKit
cp $out/uvm-boot-test $out/uvm-base-key "$app/Contents/Helpers/"
guest/build.sh "$app/Contents/Helpers" arm64
clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -o "$app/Contents/Helpers/hello" window/hello.m -framework AppKit -framework QuartzCore
guest/gvproxy.sh "$app/Contents/Helpers" "$PWD/$out/dmg/gvproxy-licenses.txt"
ln -s uvm-boot-test "$app/Contents/Helpers/uvm-start"
cp $out/uvm-boot-test "$app/Contents/Helpers/uvm-windows"
codesign -s - --force --options runtime --identifier uvm-windows "$app/Contents/Helpers/uvm-windows"
codesign -s - --force --options runtime "$app/Contents/Helpers/gvproxy"
# What starts and tests macOS for Intel Macs (intel-guests/pack.sh), if INTEL says where it is.
if [ -n "${INTEL:-}" ]; then
  mkdir -p "$app/Contents/Resources"; cp -R "$INTEL" "$app/Contents/Resources/intel"
  codesign -s - --force --options runtime --identifier uvm-vmm-core --entitlements app/entitlements.plist "$app/Contents/Resources/intel/uvm-vmm-core"
  for f in agent payload recovery; do codesign -s - --force --options runtime "$app/Contents/Resources/intel/$f"; done
fi
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.0rg4n1z4t10n.macos-uvm.boot-test</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleExecutable</key><string>BootTest</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
P
codesign -s - --force --options runtime --entitlements app/entitlements.plist "$app/Contents/Helpers/uvm-boot-test"
codesign -s - --force --options runtime "$app/Contents/Helpers/uvm-base-key"
codesign -s - --force --options runtime "$app"
codesign --verify --deep --strict "$app"
cp app/entitlements.plist pci/LICENSES.txt $out/dmg/
sed -e "s/@VOLUME@/$volume/" -e "s/macOS Boot Test/$name/g" app/sign.sh > $out/dmg/sign.sh; chmod 755 $out/dmg/sign.sh
about=README.md; [ -z "${PREVIEW:-}" ] || about=app/preview.md
sed "s,/Volumes/$name VERSION,/Volumes/$volume," "$about" > $out/dmg/README.md
[ -n "${PREVIEW:-}" ] || cp guest/remote-licenses.txt $out/dmg/
hdiutil create -quiet -volname "$volume" -srcfolder $out/dmg -ov -format UDZO "$out/$file-$VERSION.dmg"
if [ -z "${PREVIEW:-}" ]; then
  rm -rf "$out/$volume" "$out/$file-$VERSION.zip"
  cp -R $out/dmg "$out/$volume"
  (cd $out && zip -qry "$file-$VERSION.zip" "$volume" && rm -r "$volume")
fi
ls -l $out
