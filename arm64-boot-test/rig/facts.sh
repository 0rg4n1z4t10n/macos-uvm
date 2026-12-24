#!/bin/bash
# What Apple's recovery system for virtual machines holds: names, sizes and versions only.
set -uo pipefail
T=$1 C=$HOME/Library/Caches/macos-uvm-boot-test at=/tmp/uvm-base
cd "$(dirname "$0")/.."
"$T" fetch-base | grep -v progress
k=$(build/uvm-base-key "$C/base.dmg.aea") || exit
time aea decrypt -i "$C/base.dmg.aea" -o "$C/base.dmg" -key-value "base64:$k" && rm "$C/base.dmg.aea"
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
