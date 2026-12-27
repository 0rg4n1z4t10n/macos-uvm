#!/bin/bash
# flags.sh OUT VERSION...: how the files that the first program needs are marked in each version's recovery (protected by System Integrity Protection or not, owner), as 7-Zip reads them.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd); shift
look() {
  local v=$1 d; d=$(mktemp -d)
  python3 "$here/recovery.py" "$out/all.json" "$v" "$d/recovery.dmg"
  7z l -slt "$d/recovery.dmg" > "$d/all.txt"
  python3 - "$d/all.txt" <<'P'
import collections, re, sys
seen, count = {}, collections.Counter()
for block in open(sys.argv[1], errors="replace").read().split("\n\n"):
    f = dict(re.findall(r"(?m)^([A-Za-z ]+) = (.*)$", block))
    p = f.get("Path", "")
    mark = " ".join("%s=%s" % (k, f[k]) for k in ("Mode", "Characteristics", "User", "User ID", "Group ID", "Attributes") if k in f)
    count[f.get("Characteristics", "")] += 1
    if re.fullmatch(r"sbin/(launchd|mount)|usr/lib/dyld|bin/sh|System/Library/dyld/dyld_shared_cache_arm64e[^/]*|System/Library/dyld|System|usr/lib|System/Cryptexes.*|usr/lib/libSystem.B.dylib|System/Library/xpc/launchd.plist|System/Library/CoreServices/SystemVersion.plist", p):
        print(p, "|", mark)
print(count.most_common(8))
P
  7z e -y -so "$d/recovery.dmg" System/Library/CoreServices/SystemVersion.plist | grep -A1 ReleaseType || echo "no ReleaseType"
  rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
i=0
for v; do look "$v" > "$out/$v.txt" 2>&1 & ((++i % 3)) || wait; done; wait
for v; do echo "== $v"; cat "$out/$v.txt"; done
