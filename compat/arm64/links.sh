#!/bin/bash
# links.sh OUT VERSION...: does each version's recovery have every library function that the boot test's guest programs take (imports.json, from build-check.sh), and the files that the base's recipe names?
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd); shift
files=(sbin/launchd usr/bin/dscl System/Library/xpc/launchd.plist usr/libexec/rc.temporaryDataVolume.sh usr/sbin/mDNSResponder usr/sbin/mDNSResponderHelper System/Library/CoreServices/appleeventsd
  System/Library/CoreServices/SystemAppearance.bundle/Contents/Resources/DarkAqua.car System/Library/CoreServices/SystemAppearance.bundle/Contents/Resources/Aqua.car System/Library/Templates/Data/private/etc/rc.cdrom.sh)
look() {
  local v=$1 d f; d=$(mktemp -d)
  python3 "$here/recovery.py" "$out/all.json" "$v" "$d/recovery.dmg"
  7z x -y -o"$d/cache" "$d/recovery.dmg" -r 'dyld_shared_cache_arm64e*' > "$d/7z.txt" || tail -5 "$d/7z.txt"
  find "$d/cache" -name 'dyld_shared_cache_*' ! -path '*/DriverKit/*' -printf '%s %P\n'
  python3 "$here/links.py" check "$here/imports.json" "$d/cache" > "$d/links.txt" 2>&1 || true
  grep -v ': all there\|, all there' "$d/links.txt" || true
  7z l -slt "$d/recovery.dmg" | sed -n 's/^Path = //p' | sort > "$d/names.txt"
  for f in "${files[@]}"; do grep -qxF "$f" "$d/names.txt" || echo "no $f"; done
  grep -x 'Install macOS[^/]*\.app\|System/Applications/[^/]*\.app\|System/Applications/Utilities/[^/]*\.app\|Applications/[^/]*\.app' "$d/names.txt" | paste -sd, || true
  rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
i=0
for v; do look "$v" > "$out/$v.txt" 2>&1 & ((++i % 4)) || wait; done; wait
for v; do echo "== $v"; cat "$out/$v.txt"; done
