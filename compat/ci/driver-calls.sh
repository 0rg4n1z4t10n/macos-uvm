#!/bin/bash
# driver-calls.sh BUILD: which functions the virtio driver in a build's kernel collection has, and what each one calls.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sudo mkdir -p /mnt/w; sudo chown "$(id -u)" /mnt/w; cd /mnt/w
url=$(jq -r --arg b "$1" '.[]|select(.build==$b)|.source.url' "$here/../test/plan.json")
if [ "${url##*.}" = zip ]; then zip=$url; else
  python3 "$here/pkgcheck.py" "$url" save SharedSupport.dmg s.dmg | tail -1
  7z x -y -os s.dmg > /dev/null; rm s.dmg; zip=$(find s -name '*.zip' -path '*MacSoftwareUpdate*' | head -1)
fi
python3 -I "$here/base-from-zip.py" "$zip" base.dmg && rm -rf s && dmg2img -s base.dmg raw > /dev/null
7z x -y -ok raw '-r' 'BootKernelExtensions.kc' > /dev/null; kc=$(find k -name BootKernelExtensions.kc -size +10M | head -1)
python3 -I "$here/symbolize.py" "$kc" functions com.apple.driver.AppleVirtIO "${2:-.}" | c++filt -_
