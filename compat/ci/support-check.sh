#!/bin/bash
# support-check.sh BUILD: what the installer of a build of compat/test/plan.json holds for Intel. Nothing is kept.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sudo mkdir -p /mnt/w; sudo chown "$(id -u)" /mnt/w; cd /mnt/w; df -h /mnt | tail -1
url=$(jq -r --arg b "$1" '.[]|select(.build==$b)|.source.url' "$here/../test/plan.json")
python3 "$here/pkgcheck.py" "$url" save SharedSupport.dmg s.dmg || exit 1
7z l s.dmg | tail -25; 7z x -y -os s.dmg > /dev/null; rm s.dmg; find s -size +10M -exec ls -la {} +
for f in $(find s -type f \( -name '*.hfs' -o -name '*.apfs' \)); do 7z x -y -o"$f.d" "$f" > /dev/null; rm "$f"; done
zip=$(find s -name '*.zip' -path '*MacSoftwareUpdate*' | head -1); echo "zip: $zip"
python3 -I "$here/base-from-zip.py" "$zip" base.dmg && rm "$zip" && file base.dmg && 7z l base.dmg | tail -20
