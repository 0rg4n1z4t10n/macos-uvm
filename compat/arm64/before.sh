#!/bin/bash
# before.sh IMAGES VERSION...: what launchd runs before its services, from its list in recovery: name, program and conditions.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) images=$1; shift
for v in "$@"; do
  d=$(mktemp -d)
  python3 "$here/recovery.py" "$images" "$v" "$d/recovery.dmg" > /dev/null
  7z x -y -tdmg -o"$d/parts" "$d/recovery.dmg" > /dev/null
  rm "$d/recovery.dmg"
  7z x -y -tapfs -o"$d/files" "$(find "$d/parts" -name '*.apfs' -size +100M | head -1)" -r launchd.plist > /dev/null 2>&1 || true
  echo "== $v"
  python3 - "$(find "$d/files" -path '*/System/Library/xpc/launchd.plist' | head -1)" <<'P'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
print({k: len(v) if hasattr(v, "__len__") else v for k, v in d.items()})
for kind, x in d.items():
    if "oot" in kind:
        for name, t in x.items():
            print(kind, name, "|", " ".join(map(str, t.get("ProgramArguments", [t.get("Program", "")]))), "|", {k: w for k, w in t.items() if k not in ("ProgramArguments", "Program")})
P
  rm -rf "$d"
done
