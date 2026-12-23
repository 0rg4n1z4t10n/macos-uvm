#!/bin/bash
# What is inside each version's recovery image: volume layout, booter, kernel
# caches and their architectures. inspect.sh VERSION...
here=$(cd "$(dirname "$0")" && pwd)
for v in "$@"; do
  echo "== macOS $v"
  d=$(mktemp -d); python3 "$here/fetch.py" "$v" "$d" || continue
  cd "$d" || exit 1
  dmg2img -s recovery.dmg recovery.raw && python3 -I "$here/layout.py" recovery.raw && python3 -I "$here/todisk.py" recovery.raw disk.raw && python3 -I "$here/layout.py" disk.raw
  if command -v istat > /dev/null && [ -f disk.raw ]; then
    n=$(fls -r -p -o 2048 -f hfs disk.raw | awk -F'\t' '/Startup\/kernelcache$/{print $1}' | sed 's/.* //; s/:$//' | head -1)
    [ -n "$n" ] && istat -o 2048 -f hfs disk.raw "$n" | head -60 | cut -c1-200
  fi
  rm -f recovery.raw disk.raw
  7z l recovery.dmg > outer.txt 2>&1; grep -E "^(Type|Method|Path) =" outer.txt | sort | uniq -c | head -8
  7z x -y -oouter recovery.dmg > /dev/null 2>&1
  find outer -maxdepth 2 | head -30
  img=$(find outer -maxdepth 2 -size +50M -type f | head -1)
  if [ -n "$img" ] && ! find outer -name boot.efi | grep -q .; then 7z x -y -oinner "$img" > /dev/null 2>&1; find inner -maxdepth 2 | head -20; fi
  find . \( -name 'boot.efi' -o -name 'kernelcache*' -o -name 'prelinkedkernel*' -o -name 'immutablekernel*' -o -name mach_kernel -o -path '*Kernels/kernel*' -o -name 'BootKernelExtensions.kc' -o -name 'BaseSystem.*' -o -name 'com.apple.Boot.plist' -o -name PlatformSupport.plist \) -type f | while read -r f; do
    printf '%s %s %s\n' "$f" "$(stat -c %s "$f")" "$(file -b "$f" | cut -c1-140)"; done
  find . -name kernelcache -type f | while read -r f; do python3 -I "$here/fatinfo.py" "$f"; done
  p=$(find . -name SystemVersion.plist | head -1); [ -n "$p" ] && grep -A1 -E "ProductVersion|ProductBuild" "$p" | grep string | tr -d '\t\n'; echo
  p=$(find . -name com.apple.Boot.plist | head -1); [ -n "$p" ] && cat "$p"
  find . -name '*.kext' -maxdepth 9 | grep -iE 'AHCI|VirtIO|vmxnet|8254|82574|AppleSMC|Skywalk' | head -40
  cd /; rm -rf "$d"
done
