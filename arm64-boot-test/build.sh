#!/bin/bash
# Builds build/uvm-boot-test, the app and the DMG; "build.sh tool" builds only the first, and "build.sh parts DIR" what the uvm
# tool needs on Apple silicon: uvm-start with its helpers and licences (docs/apple-silicon/uvm-tool.md). Needs an Apple silicon SDK of macOS 15 or later,
# or Linux with clang, zig 0.15.2 and python3 (linux/README.md).
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${VERSION:-0.0.1}
out=build; rm -rf $out; mkdir -p $out
mac=1; [ "$(uname -s)" = Darwin ] || { mac=; . linux/setup.sh; }
arch=arm64; [ "${1:-}" = tool ] && [ -n "$mac" ] && arch=$(uname -m)
flags=(-arch "$arch" -mmacosx-version-min=15.0 -Ipci -O2 -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -DVERSION="\"$VERSION\"")
src=(src/main.m src/base.m src/image.m src/fetch.m src/loader.c src/dt.c src/own.c)
# An Intel Mac can only unpack and place the kernel, for the check under emulation.
[ "$arch" = arm64 ] && src+=(src/start.m src/devices.m src/vmm.c src/ask.c src/remote.m src/bridge.c pci/*.c src/probe.c src/decode.c src/aes.c src/probe_guest.S gfx/gfx.m window/host.m -framework AppKit -framework QuartzCore -framework IOSurface -framework Metal -framework ParavirtualizedGraphics -framework Hypervisor -framework Virtualization)
clang "${flags[@]}" -fobjc-arc -o $out/uvm-boot-test "${src[@]}" -framework Foundation -lcompression
codesign -s - --force --options runtime --entitlements app/entitlements.plist $out/uvm-boot-test
if [ -n "$mac" ]; then swiftc -O -target "$arch-apple-macos15.0" -o $out/uvm-base-key src/basekey.swift
else linux/parts.sh $out "$(sha256sum < src/basekey.swift | cut -c1-16)" uvm-base-key; fi
[ "${1:-}" = tool ] && exit
if [ "${1:-}" = parts ]; then
  to=${2:?the folder for the parts}; mkdir -p "$to/licenses"; to=$(cd "$to" && pwd)
  cp $out/uvm-boot-test "$to/uvm-start"
  cp $out/uvm-base-key "$to/"
  NO_REMOTE=1 guest/build.sh "$to" arm64
  guest/gvproxy.sh "$to"
  codesign -s - --force --options runtime "$to/gvproxy"
  codesign -s - --force --options runtime "$to/uvm-base-key"
  codesign -s - --force --options runtime --identifier uvm-start --entitlements app/entitlements.plist "$to/uvm-start"
  cp pci/LICENSES.txt "$to/licenses/pci.txt"
  cp guest/gvproxy-licenses.txt "$to/licenses/gvproxy.txt"
  ls -l "$to"
  exit
fi
app="$out/dmg/macOS Boot Test.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
sed -e "s/@DOWNLOAD@/${DOWNLOAD:-About 1.7 GB}/" -e "s/@DISK@/${DISK:-About 5.5 GB}/" -e "s/@SAFARI@/${SAFARI:-7.9 GB}/" app/App.m > $out/App.m
clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -o "$app/Contents/MacOS/BootTest" $out/App.m -framework AppKit
cp $out/uvm-boot-test $out/uvm-base-key "$app/Contents/Helpers/"
guest/build.sh "$app/Contents/Helpers" arm64
clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -o "$app/Contents/Helpers/hello" window/hello.m -framework AppKit -framework QuartzCore
guest/gvproxy.sh "$app/Contents/Helpers"
ln -s uvm-boot-test "$app/Contents/Helpers/uvm-start"
codesign -s - --force --options runtime "$app/Contents/Helpers/gvproxy"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.0rg4n1z4t10n.macos-uvm.boot-test</string>
<key>CFBundleName</key><string>macOS Boot Test</string>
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
cp README.md app/entitlements.plist app/sign.sh pci/LICENSES.txt guest/gvproxy-licenses.txt guest/remote-licenses.txt $out/dmg/
hdiutil create -quiet -volname "macOS Boot Test" -srcfolder $out/dmg -ov -format UDZO "$out/macos-boot-test-$VERSION.dmg"
rm -rf "$out/macOS Boot Test" "$out/macos-boot-test-$VERSION.zip"
cp -R $out/dmg "$out/macOS Boot Test"
(cd $out && zip -qry "macos-boot-test-$VERSION.zip" "macOS Boot Test" && rm -r "macOS Boot Test")
ls -l $out
