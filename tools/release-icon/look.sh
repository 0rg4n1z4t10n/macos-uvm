#!/bin/bash
# look.sh VERSION[-BUILD] x86_64|arm64: what a release's recovery system holds as its own icon: names, formats, sizes, and where the two kinds differ. Shows no picture.
set -uo pipefail
python3 tools/release-icon/recovery.py "$1" /tmp/b.dmg "$2" || exit 1
mkdir /tmp/b; cd /tmp/b; 7z x -y -o. ../b.dmg > /dev/null 2>&1; for v in $(find . -maxdepth 2 -type f \( -name '*.hfs' -o -name '*.apfs' \)); do 7z x -y -o"$v.d" "$v" > /dev/null 2>&1; done
find . -maxdepth 4 -name 'Install *.app' | while read -r a; do echo "APP $1 $2 ${a#./}"; python3 -I "$OLDPWD/tools/release-icon/sizes.py" "$a/Contents"; done
cd "$OLDPWD"; root=$(dirname "$(find /tmp/b -maxdepth 4 -name 'Install *.app' | grep -v CoreServices | head -1)"); bash tools/release-icon/release-icon.sh "$root" /tmp/out.icns; file /tmp/out.icns; ls -l /tmp/out.icns | cut -d' ' -f5
