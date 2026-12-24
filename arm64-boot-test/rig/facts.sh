#!/bin/bash
# What Apple's recovery system for virtual machines holds: names, sizes and versions only.
set -uo pipefail
T=$1 C=$HOME/Library/Caches/macos-uvm-boot-test at=/tmp/uvm-base
cd "$(dirname "$0")/.."
"$T" fetch-base | grep -v progress
if [ -f "$C/base.dmg.aea" ]; then
  python3 rig/aea.py "$C/base.dmg.aea"; /usr/bin/aea 2>&1 | head -40; aea id -i "$C/base.dmg.aea"
fi
"$T" fetch-part Cryptex1,AppOS apps.dmg | tail -3; mkdir -p /tmp/uvm-apps
hdiutil attach -quiet -nobrowse -noverify -readonly -mountpoint /tmp/uvm-apps "$C/apps.dmg" && { cd /tmp/uvm-apps; find . -maxdepth 7 | head -150; du -xk -d 6 . | sort -rn | head -20; cd - > /dev/null; hdiutil detach -quiet /tmp/uvm-apps; }
mkdir -p /tmp/uvm-ram
hdiutil attach -quiet -nobrowse -noverify -readonly -imagekey diskimage-class=CRawDiskImage -mountpoint /tmp/uvm-ram "$C/ramdisk.raw" && { cd /tmp/uvm-ram
  find . -iname "*windowserver*" -o -iname "skylight*" -o -iname "webkit*" -o -iname "*metal*" -o -iname "*paravirt*" -o -iname "hiservices*" -o -iname "curl" -o -iname "perl*" -maxdepth 8 | head -60
  ls System/Library/Frameworks System/Library/PrivateFrameworks | tr '\n' ' '; cd - > /dev/null; hdiutil detach -quiet /tmp/uvm-ram; }
[ -f "$C/base.dmg" ] || exit 0
file "$C/base.dmg"; hdiutil imageinfo "$C/base.dmg" 2>&1 | head -60
mkdir -p $at; hdiutil attach -nobrowse -noverify -readonly -mountpoint $at "$C/base.dmg" || { hdiutil attach -nomount -readonly "$C/base.dmg"; diskutil list; exit; }
diskutil info $at | grep -v UUID; df -k $at | tail -1
cd $at; cat System/Library/CoreServices/SystemVersion.plist | grep string; ls -la . Applications System/Applications System/Cryptexes/* 2>&1 | head -80
du -xk -d 4 . 2> /dev/null | sort -rn | head -50
find . -name "dyld_shared_cache*" -exec ls -laO {} +
for f in sbin/launchd bin/{sh,bash,zsh} usr/bin/{true,curl,perl,ssh,open,osascript} usr/libexec/{amfid,xpcproxy,runningboardd,lsd} System/Library/PrivateFrameworks/SkyLight.framework \
  System/Library/CoreServices/{WindowServer,Dock.app,Finder.app,loginwindow.app,SystemUIServer.app,Recovery*} System/Library/Frameworks/{WebKit,ParavirtualizedGraphics,Metal,VideoToolbox}.framework \
  usr/sbin/{WindowServer,cfprefsd,distnoted}; do ls -ldO "$f" 2>&1; done
find . -name "Safari*" -maxdepth 7 | head -40; ls System/Library/Extensions | tr '\n' ' '; echo
ls System/Library/LaunchDaemons System/Library/LaunchAgents | tr '\n' ' '; echo
plutil -p System/Library/xpc/launchd.plist 2> /dev/null | grep '^  *"/.*=> {' | tr -s ' \n' ' ' | cut -c1-30000; echo
ls System/Library/Displays System/Library/VideoCodecs System/Library/Video 2>&1 | head
cd /; hdiutil detach -quiet $at
