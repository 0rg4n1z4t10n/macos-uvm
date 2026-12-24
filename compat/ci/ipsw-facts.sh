#!/bin/bash
# Does Apple's restore image for Apple silicon also hold the Intel system?
# Reads it on Linux, keeps nothing. ipsw-facts.sh BUILD
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
url=$(python3 -c 'import json,sys; print(next(a["url"] for a in json.load(open(sys.argv[1]))["addresses"] if a["build"]==sys.argv[2] and a["kind"]=="ipsw"))' "$here/../releases.json" "$1")
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc /opt/hostedtoolcache/CodeQL; df -h / | tail -1
d=$(mktemp -d); cd "$d" || exit 1
python3 "$here/ipsw_part.py" "$url" system.dmg; ls -l; head -c 4 system.dmg | xxd
7z l system.dmg | head -40 | cut -c1-160
7z x -y -oout system.dmg > /dev/null 2>&1; rm system.dmg; df -h / | tail -1
f=$(find out -type f -size +1G | head -1); echo "inside: $f"
[ -z "$f" ] || { 7z l "$f" > list.txt 2>&1; head -30 list.txt | cut -c1-160; wc -l list.txt; }
grep -E "KernelCollections/|dyld_shared_cache_|PrelinkedKernels/|Kernels/kernel|CoreServices/boot.efi|SystemVersion.plist$" list.txt | cut -c1-200 | head -40
7z x -y -osys "$f" "*KernelCollections/BootKernelExtensions.kc" "*CoreServices/SystemVersion.plist" "*sbin/launchd" "*bin/bash" "*usr/lib/dyld" -r > /dev/null 2>&1
find sys -type f -size +0 | while read -r x; do printf '%s: %s\n' "$x" "$(file -b "$x" | cut -c1-160)"; done
root=$(find sys -type d -name System -maxdepth 4 | head -1); [ -z "$root" ] || python3 -I "$here/fastpath_facts.py" "${root%/System}" work
exit 0
