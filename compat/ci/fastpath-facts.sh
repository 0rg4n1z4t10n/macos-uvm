#!/bin/bash
# What our fast start would find in a version's recovery image. Reads Apple's
# files on Linux, runs none of them, keeps nothing. fastpath-facts.sh VERSION
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); v=$1
d=$(mktemp -d); python3 "$here/fetch.py" "$v" "$d" || exit 1
cd "$d" || exit 1
dmg2img -s recovery.dmg recovery.raw > /dev/null || 7z x -y -oalt recovery.dmg > /dev/null
rm -f recovery.dmg; [ -f recovery.raw ] || mv "$(find alt -type f -size +100M | head -1)" recovery.raw
7z l recovery.raw 2> /dev/null | grep -E "^(Type|Method|File System) =" | sort | uniq -c
7z x -y -oout recovery.raw > /dev/null 2>&1
for i in 1 2; do
  find out -name sbin -maxdepth 6 | grep -q . && break
  find out \( -name '*.hfs' -o -name '*.hfsx' -o -name '*.apfs' -o -name '*.dmg' -o -name '*.img' \) -type f | while read -r f; do 7z x -y -o"$f.d" "$f" > /dev/null 2>&1; rm -f "$f"; done
done
root=$(find out -type d -name sbin -not -path '*/usr/*' | head -1); root=${root%/sbin}
echo "root: ${root:-not found}"; [ -n "$root" ] || { find out -maxdepth 3 | head -30; exit 1; }
sudo chmod -R u+rwX "$root"
# 7z leaves some of the files empty that HFS+ stores compressed
if [ -z "$(find "$root" \( -name 'kernelcache' -o -name prelinkedkernel -o -name immutablekernel -o -name BootKernelExtensions.kc \) -size +1M)" ]; then
  python3 -I "$here/todisk.py" recovery.raw disk.raw || mv recovery.raw disk.raw
  fls -r -p -o 2048 -f hfs disk.raw > list.txt 2> /dev/null || { mmls disk.raw; o=$(mmls disk.raw | awk '/Apple_HFS|HFS/ {print $3+0; exit}'); fls -r -p -o "$o" -f hfs disk.raw > list.txt; }
  grep -E 'Kernels/|kernelcache' list.txt | head
  for f in $(grep -oE '[^\t]*(prelinkedkernel|immutablekernel|BootKernelExtensions.kc|/kernelcache)$' list.txt | sort -u); do
    n=$(awk -F'\t' -v f="$f" '$2 == f {print $1}' list.txt | head -1 | sed 's/.* //; s/:$//')
    istat -o "${o:-2048}" -f hfs disk.raw "$n" | grep -iE 'compress|Type:|size' | head -8
    icat -o "${o:-2048}" -f hfs disk.raw "$n" > k.bin; ls -l k.bin; head -c 16 k.bin | xxd; [ -s k.bin ] && cp k.bin "$root/$f"
  done
fi
rm -f recovery.raw disk.raw
python3 -I "$here/fastpath_facts.py" "$root" "$d/work"
