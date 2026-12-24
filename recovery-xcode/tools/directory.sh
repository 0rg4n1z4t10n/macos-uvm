#!/bin/bash
# directory.sh ROOT: user lookups in a recovery root. Recovery starts
# opendirectoryd with one service name of full macOS's five or so, so every
# getpwuid() fails after a round trip to launchd (xcodebuild makes thousands).
# Take full macOS's job, its modules and this Mac's user database.
d=$1 t=$1/System/Library/Templates/Data L=System/Library/LaunchDaemons
rm -f "$d/$L/com.apple.opendirectorydInstaller.plist"
cp "/$L/com.apple.opendirectoryd.plist" "$d/$L/"
ditto /System/Library/OpenDirectory "$d/System/Library/OpenDirectory"
mkdir -p "$t/private/var/db/dslocal"; ditto /private/var/db/dslocal "$t/private/var/db/dslocal"
[ -d /Library/Preferences/OpenDirectory ] && ditto /Library/Preferences/OpenDirectory "$t/Library/Preferences/OpenDirectory"
ls "$t/private/var/db/dslocal/nodes/Default" | head -3; plutil -p "$d/$L/com.apple.opendirectoryd.plist" | grep opendirectoryd
