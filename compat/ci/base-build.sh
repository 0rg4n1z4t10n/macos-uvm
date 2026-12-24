#!/bin/bash
# base-build.sh < FOLDERS: the version and build of the BaseSystem.dmg in each folder of Apple's download server, checked
# against the chunk list beside it. Keeps nothing.
while read -r base; do
  d=$(mktemp -d); cd "$d" || exit 1
  if curl -fsS -O "${base}BaseSystem.dmg" -O "${base}BaseSystem.chunklist"; then
    python3 -I -c '
import hashlib, struct
c = open("BaseSystem.chunklist", "rb").read()
n, at = struct.unpack_from("<2Q", c, 12)
with open("BaseSystem.dmg", "rb") as f:
    good = c[:4] == b"CNKL" and all(hashlib.sha256(f.read(struct.unpack_from("<I", c, at + 36 * i)[0])).digest() == c[at + 36 * i + 4:at + 36 * i + 36] for i in range(n)) and not f.read(1)
print("CHUNKS %d %s" % (n, "good" if good else "WRONG"))'
    dmg2img -s BaseSystem.dmg raw > /dev/null; 7z x -y -oout raw > /dev/null 2>&1; rm -f raw
    find out \( -name '*.hfs' -o -name '*.hfsx' \) -print0 | while IFS= read -r -d '' f; do 7z x -y -o"$f.d" "$f" > /dev/null 2>&1; rm -f "$f"; done
    find out -name SystemVersion.plist -size +0 -print0 | xargs -0 cat | grep -A1 -E 'ProductBuildVersion|ProductVersion' | grep -o '<string>[^<]*' | sort -u | paste -sd' ' | sed "s|^|BUILD $base |"
  else
    echo "BUILD $base not there"
  fi
  cd /; sudo rm -rf "$d"
done
