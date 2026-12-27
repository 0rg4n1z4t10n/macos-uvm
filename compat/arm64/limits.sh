#!/bin/bash
# limits.sh OUT VERSION...: which launch constraints Apple gives the first programs of each version's recovery (limits.py).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd); shift
programs=(sbin/launchd bin/bash bin/sh sbin/mount usr/lib/dyld usr/libexec/trustd usr/sbin/syslogd usr/libexec/logd usr/sbin/cfprefsd)
look() {
  local v=$1 d; d=$(mktemp -d)
  python3 "$here/recovery.py" "$out/all.json" "$v" "$d/recovery.dmg"
  7z x -y -tdmg -o"$d/parts" "$d/recovery.dmg" > /dev/null
  rm "$d/recovery.dmg"
  7z x -y -tapfs -o"$d/files" "$(find "$d/parts" -name '*.apfs' -size +100M | head -1)" -r launchd bash sh mount dyld trustd syslogd logd cfprefsd > /dev/null 2>&1 || true
  python3 "$here/limits.py" "$out/all.json" "$v" "$d/files" "${programs[@]}"
  rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
i=0
for v in "$@"; do
  look "$v" > "$out/limits-$v.txt" 2>&1 &
  i=$((i + 1)); [ $((i % 3)) -ne 0 ] || wait
done
wait
for v in "$@"; do echo "== $v"; cat "$out/limits-$v.txt"; done
