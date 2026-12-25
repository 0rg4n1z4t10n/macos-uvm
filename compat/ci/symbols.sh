#!/bin/bash
# symbols.sh BUILD,ADDRESS[,ADDRESS...]: which driver and function of a build's kernel collection an address of a panic is in.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); IFS=, read -ra a <<< "$1"
sudo mkdir -p /mnt/w; sudo chown "$(id -u)" /mnt/w; cd /mnt/w
url=$(jq -r --arg b "${a[0]}" '.[]|select(.build==$b)|.source.url' "$here/../test/plan.json")
if [ "${url##*.}" = zip ]; then zip=$url; else
  python3 "$here/pkgcheck.py" "$url" save SharedSupport.dmg s.dmg | tail -1
  7z x -y -os s.dmg > /dev/null; rm s.dmg; zip=$(find s -name '*.zip' -path '*MacSoftwareUpdate*' | head -1)
fi
python3 -I "$here/base-from-zip.py" "$zip" base.dmg && rm -rf s && dmg2img -s base.dmg raw > /dev/null
7z x -y -ok raw '-r' 'BootKernelExtensions.kc' > /dev/null; kc=$(find k -name BootKernelExtensions.kc -size +10M | head -1); ls -la "$kc"
python3 -I "$here/symbolize.py" "$kc" "${a[@]:1}"
