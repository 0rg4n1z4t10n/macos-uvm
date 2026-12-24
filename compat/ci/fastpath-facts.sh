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
rm -f recovery.raw
python3 -I "$here/fastpath_facts.py" "$root" "$d/work"
kc=$(find "$root" -name BootKernelExtensions.kc -size +1M | head -1)
if [ -n "$kc" ]; then
  curl -fsS -o "$d/netkey.py" https://raw.githubusercontent.com/0rg4n1z4t10n/macos-uvm/claude/project-thread-zzi2w0/vmm/guest/netkey.py
  echo "FACT netkey.py: $(python3 -I "$d/netkey.py" "$kc" com.apple.security.uvm-names-network-interfaces 2>&1 | tail -1 | sed 's|.*: ||')"
fi
