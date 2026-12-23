#!/bin/bash
# Which parts of a bootable system Apple's combo updates hold, for the versions
# that Apple offers no installer for. inspect-update.sh VERSION
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
url=$(python3 -c 'import json,sys; print(next(v["update"] for v in json.load(open(sys.argv[1])) if v["version"]==sys.argv[2]))' "$here/../versions.json" "$1")
d=$(mktemp -d); cd "$d" || exit 1
f=$(basename "$url"); curl -fsSL -o "$f" "$url"; ls -l "$f"
mkdir x; case $f in *.tar) tar -C x -xf "$f" ;; *) 7z x -y -ox "$f" > /dev/null 2>&1 ;; esac; rm "$f"
find x -name '*.pkg.tar' | while read -r p; do tar -C x -xf "$p"; rm "$p"; done
for _ in 1 2 3; do
  find x -type f \( -name '*.pkg' -o -name '*.hfs' -o -name '*.dmg' \) | while read -r p; do mkdir "$p.d" && 7z x -y -o"$p.d" "$p" > /dev/null 2>&1; rm "$p"; done
done
find x -maxdepth 6 | head -40
mkdir root
find x -type f \( -name Payload -o -name 'Payload~' -o -name Archive.pax.gz -o -name '*.pax.gz' -o -name '*.cpio' \) | while read -r p; do
  echo "payload $p $(stat -c %s "$p") $(file -b "$p" | cut -c1-60)"
  case $(file -b "$p") in gzip*) c="gzip -dc" ;; bzip2*) c="bzip2 -dc" ;; *) c=cat ;; esac
  $c "$p" | (cd root && cpio -idmu --no-absolute-filenames 2>/dev/null)
done
cd root || exit 1; du -sh .; ls
for p in mach_kernel sbin/launchd bin/sh bin/bash sbin/mount_hfs sbin/fsck_hfs usr/lib/dyld usr/lib/libSystem.B.dylib usr/lib/libgcc_s.1.dylib etc/rc System/Library/CoreServices/boot.efi System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation System/Library/PrivateFrameworks/CoreGraphics* System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/CoreGraphics.framework/Versions/A/Resources/WindowServer private/var/db/dyld; do
  for q in $p; do [ -e "$q" ] && echo "HAVE $q $(file -b "$q" | head -1 | cut -c1-110)" || echo "MISSING $q"; done; done
for k in AppleAHCIPort IOAHCIFamily IOPCIFamily AppleACPIPlatform AppleSMC AppleRTC AppleHPET AppleAPIC AppleSMBIOS AppleEFIRuntime IOStorageFamily IOACPIFamily IOPlatformPluginFamily IOUSBFamily IOHIDFamily AppleLPC IOGraphicsFamily IONDRVSupport ApplePS2Controller IONetworkingFamily AppleIntelCPUPowerManagement System IOATAFamily AppleFileSystemDriver IOSCSIArchitectureModelFamily BootCache; do
  k=System/Library/Extensions/$k.kext
  if [ -d "$k" ]; then n=$(basename "$k" .kext); e=$(ls -d "$k/Contents/MacOS/$n" "$k/$n" 2>/dev/null | head -1); echo "HAVE $k plist=$(ls "$k/Contents/Info.plist" "$k/Info.plist" 2>/dev/null | head -1 | sed 's/.*kext//') ${e#"$k"} $(file -b "${e:-/dev/null}" | tr '\n' ' ' | cut -c1-160)"; else echo "MISSING $k"; fi
done
ls System/Library/Extensions* | wc -l
find . -name 'boot.efi*' -exec file {} +
ls -la . System/Library/Extensions/IOPCIFamily.kext System/Library/Extensions/System.kext System/Library/Extensions/System.kext/PlugIns System/Library/Extensions/IOACPIFamily.kext 2>&1 | head -80
ls usr/lib/*.dylib | wc -l; ls sbin usr/libexec System/Library/LaunchDaemons etc private/etc 2>/dev/null | tr '\n' ' '; ls System/Library/Extensions | tr '\n' ' '
echo; echo "== who depends on what, and where IODTPlatformExpert comes from"
E=System/Library/Extensions
for k in AppleACPIPlatform AppleSMC AppleRTC AppleHPET IOPCIFamily IOACPIFamily AppleSMBIOS AppleEFIRuntime; do
  p=$E/$k.kext/Contents/Info.plist; [ -f "$p" ] || p=$E/$k.kext/Info.plist; [ -f "$p" ] || continue
  python3 -I -c 'import plistlib,sys; p=plistlib.load(open(sys.argv[1],"rb")); print(sys.argv[1].split("/")[3], p.get("CFBundleVersion"), {k:v for k,v in p.items() if k.startswith("OSBundle")})' "$p"
done
find $E/System.kext -type f | while read -r f; do printf '%s %s refs=%s\n' "$f" "$(file -b "$f" | head -1 | cut -c1-70)" "$(grep -c -a 'ZTV18IODTPlatformExpert' "$f")"; done
[ -f $E/IOACPIFamily.kext/Contents/MacOS/IOACPIFamily ] && strings -a $E/IOACPIFamily.kext/Contents/MacOS/IOACPIFamily | grep -iE "version|^__ZT|com.apple" | sort -u | head -40
