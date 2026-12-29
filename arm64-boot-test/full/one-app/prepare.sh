#!/bin/bash
# prepare.sh UID AGENTS-KEPT SERVICES-OFF   in the VM, as root, on a copy of the user's disk: from the next start on, launchd starts only what an app needs
set -euo pipefail
lists=/private/var/db/com.apple.xpc.launchd
label() { plutil -extract Label raw -o - "$1" 2> /dev/null || true; }
{
    echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
    for p in /System/Library/LaunchA{gents,ngels}/*.plist; do label "$p"; done | sort -u | grep -vxFf "$2" | sed 's/.*/<key>&<\/key><true\/>/'
    echo '</dict></plist>'
} > "$lists/disabled.$1.new"
plutil -lint -s "$lists/disabled.$1.new"
mv "$lists/disabled.$1.new" "$lists/disabled.$1.plist"
while read -r s; do launchctl disable "system/$s"; done < "$3"
home=$(dscl . -search /Users UniqueID "$1" | awk 'NR == 1 { print $1 }' | xargs -I{} dscl . -read /Users/{} NFSHomeDirectory | sed 's/^NFSHomeDirectory: //')
rm -rf "$home/Library/Group Containers/group.com.apple.loginwindow.persistent-apps" "$home"/Library/Preferences/ByHost/com.apple.loginwindow.*.plist
sync
