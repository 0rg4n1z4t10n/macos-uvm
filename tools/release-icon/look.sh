#!/bin/bash
# look.sh VERSION: names, sizes and pixel sizes of what may be the release's own icon in its recovery system. Shows no picture.
set -uo pipefail
python3 tools/apple-index/fetch.py "$1" recovery /tmp/b.dmg || exit 1
cd /tmp; 7z l b.dmg | tail -3
7z x -y -ob b.dmg > /dev/null 2>&1; for v in $(find b -maxdepth 2 -type f \( -name '*.hfs' -o -name '*.apfs' \)); do 7z x -y -o"$v.d" "$v" > /dev/null 2>&1; done
cd b; echo "APPS $1"; find . -name '*.app' -maxdepth 6 | grep -iE 'install|about|util' | head -20
echo "NAMES $1"; find . \( -iname '*InstallAssistant*' -o -iname 'ProductPageIcon*' -o -iname '*SystemLogo*' -o -iname '*OSLogo*' -o -iname '*macos*icon*' -o -iname '*osx*.icns' -o -iname '*release*icon*' \) -not -type d | head -40 | while read -r f; do stat -c '%s %n' "$f"; done
echo "ICNS $1"; find . \( -path '*Install*' -o -path '*About*' -o -path '*CDIS*' -o -path '*Setup*' -o -path '*Startup*' -o -path '*Language*' \) \( -name '*.icns' -o -name 'Assets.car' -o -name '*.tif*' -o -name '*.heic' \) -not -type d | head -60 | while read -r f; do stat -c '%s %n' "$f"; done
