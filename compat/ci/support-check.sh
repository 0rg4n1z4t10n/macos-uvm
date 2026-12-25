#!/bin/bash
# support-check.sh BUILD: does the installer of a build of compat/test/plan.json give a whole recovery system for Intel? Nothing is kept.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sudo mkdir -p /mnt/w; sudo chown "$(id -u)" /mnt/w; cd /mnt/w
url=$(jq -r --arg b "$1" '.[]|select(.build==$b)|.source.url' "$here/../test/plan.json")
if [ "${url##*.}" = zip ]; then zip=$url; else
  python3 "$here/pkgcheck.py" "$url" save SharedSupport.dmg s.dmg || exit 1
  7z x -y -os s.dmg > /dev/null; rm s.dmg
  zip=$(find s -name '*.zip' -path '*MacSoftwareUpdate*' | head -1)
fi
time python3 -I "$here/base-from-zip.py" "$zip" base.dmg && rm -rf s && dmg2img base.dmg raw | tail -2 && 7z l raw > list; grep -m2 -E "^Type" list; grep -E "/SystemVersion.plist$|BootKernelExtensions.kc$" list; [ -s raw ]
