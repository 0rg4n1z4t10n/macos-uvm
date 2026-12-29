#!/bin/bash
# Signs the boot test with your own certificate.
# usage: bash "/Volumes/@VOLUME@/sign.sh" "Developer ID Application: Your Name (TEAMID)" [APP]
# APP is "/Applications/macOS Boot Test.app" unless you name another copy.
set -euo pipefail
[ $# -ge 1 ] || { sed -n '3,4s/^# //p' "$0"; echo "Your certificates:"; security find-identity -v -p codesigning; exit 64; }
here=$(cd "$(dirname "$0")" && pwd) app=${2:-/Applications/macOS Boot Test.app}
tool=$app/Contents/Helpers/uvm-boot-test
[ -f "$tool" ] || { echo "The app isn't at $app. Drag it to Applications first."; exit 1; }
stamp=(--timestamp); [ "$1" = - ] && stamp=()
for n in gvproxy hostfs uvm-base-key uvm-ticket; do codesign --force --sign "$1" --options runtime ${stamp[@]+"${stamp[@]}"} "$app/Contents/Helpers/$n"; done
intel=$app/Contents/Resources/intel
if [ -d "$intel" ]; then
  for n in agent payload recovery; do codesign --force --sign "$1" --options runtime ${stamp[@]+"${stamp[@]}"} "$intel/$n"; done
  codesign --force --sign "$1" --options runtime ${stamp[@]+"${stamp[@]}"} --entitlements "$here/entitlements.plist" "$intel/uvm-vmm-core"
fi
codesign --force --sign "$1" --options runtime ${stamp[@]+"${stamp[@]}"} --entitlements "$here/entitlements.plist" "$tool"
codesign --force --sign "$1" --options runtime ${stamp[@]+"${stamp[@]}"} "$app"
codesign --verify --deep --strict --verbose=1 "$app"
codesign --display --entitlements - "$tool" 2>/dev/null | grep -q com.apple.security.hypervisor || { echo "The hypervisor entitlement is missing."; exit 1; }
echo "Signed: $app"
