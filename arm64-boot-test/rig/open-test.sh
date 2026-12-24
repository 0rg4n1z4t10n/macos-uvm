#!/bin/bash
# Opens the published app as a downloaded one: first with the quarantine mark that a browser sets, then after "xattr -cr".
# usage: open-test.sh VERSION SHA256 OUTPUT_DIR
set -uo pipefail
version=$1 sum=$2 out=$3; mkdir -p "$out"
app="/Applications/macOS Boot Test.app" main=BootTest tool=uvm-boot-test cache=~/Library/Caches/macos-uvm-boot-test
fails=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
step() { printf '\n== %s\n' "$1"; }
shot() { screencapture -x "$out/$1.png" 2>&1 | head -2; }
policy_log() { log show --last "$1" --info --style compact --predicate \
  'process == "syspolicyd" OR process == "CoreServicesUIAgent" OR subsystem == "com.apple.syspolicy" OR eventMessage CONTAINS "BootTest" OR eventMessage CONTAINS "uvm-boot-test"' 2>/dev/null |
  grep -i "boot.test\|BootTest\|quarantine\|gk\|deni\|reject" | cut -c1-300 | tail -40; }

sw_vers; uname -m; spctl --status
step "Download, with a browser's mark"
curl -fsSLo /tmp/boot-test.dmg "https://github.com/0rg4n1z4t10n/macos-uvm/releases/download/boot-test-$version/macos-boot-test-$version.dmg"
check "the DMG is the published one" 'echo "$sum  /tmp/boot-test.dmg" | shasum -a 256 -c - > /dev/null'
cp /tmp/boot-test.dmg /tmp/cleared.dmg
xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" /tmp/boot-test.dmg
xattr -l /tmp/boot-test.dmg
hdiutil attach -quiet -nobrowse -mountpoint /tmp/boot-test /tmp/boot-test.dmg; mount | grep /tmp/boot-test
ditto "/tmp/boot-test/macOS Boot Test.app" "$app"
xattr -lr "$app"
check "the mark carries over to the app" 'xattr -p com.apple.quarantine "$app" > /dev/null 2>&1'
check "the mark carries over to the helper" 'xattr -p com.apple.quarantine "$app/Contents/Helpers/$tool" > /dev/null 2>&1'

step "Open with the mark"
spctl --assess --type execute -vv "$app" 2>&1
codesign -dv "$app" 2>&1 | grep -i "signature\|flags\|identifier"
(open "$app" 2>&1 | head -3) & sleep 15
if pgrep -x $main > /dev/null; then echo "the app started with the mark on"; else echo "the app did not start with the mark on"; fi
shot marked; policy_log 1m
pkill -x $main; pkill -x CoreServicesUIAgent; sleep 2

step "Open after xattr -cr"
xattr -cr "$app"
check "no mark is left" '! xattr -lr "$app" | grep -q quarantine'
codesign --verify --deep --strict --verbose=1 "$app" 2>&1
spctl --assess --type execute -vv "$app" 2>&1
open "$app"; echo "open returned $?"; sleep 8
pid=$(pgrep -x $main)
check "the app runs" '[ -n "$pid" ]'
check "LaunchServices started it from Applications" 'ps -o ppid=,comm= -p "$pid" | grep -q "^ *1 /Applications/macOS Boot Test.app"'
shot opened
osascript -e "tell application \"System Events\" to tell process \"$main\"" -e 'set frontmost to true' -e 'delay 1' -e 'keystroke return' -e 'end tell' 2>&1
helper=""
for _ in $(seq 50); do helper=$(pgrep -P "$pid" -x $tool) && break; sleep 0.2; done
check "the app starts its helper" '[ -n "$helper" ]'
for _ in $(seq 100); do grep -q "end of report" "$cache/report.txt" 2>/dev/null && break; sleep 1; done
sleep 1; shot reported
check "the helper gets past the entitlement, up to the runner's missing hypervisor" 'grep -q "returned 0xfae9400f" "$cache/report.txt"'
check "the report ends cleanly" 'grep -q "end of report" "$cache/report.txt"'
grep -v "^manifest\|^progress" "$cache/report.txt"
policy_log 3m
osascript -e "tell application \"macOS Boot Test\" to quit" 2>&1; sleep 2
check "nothing is left running" '! pgrep -x $main > /dev/null && ! pgrep -x $tool > /dev/null'

step "Clear the DMG instead of the app"
xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" /tmp/cleared.dmg; xattr -cr /tmp/cleared.dmg
hdiutil attach -quiet -nobrowse -mountpoint /tmp/cleared /tmp/cleared.dmg
ditto "/tmp/cleared/macOS Boot Test.app" "/tmp/copy.app"
check "an app copied from a cleared DMG has no mark" '! xattr -lr /tmp/copy.app | grep -q quarantine'
printf '\n%s failed\n' "$fails"
exit "$fails"
