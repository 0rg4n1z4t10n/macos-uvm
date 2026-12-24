#!/bin/bash
# What this Mac's own system holds that a VM could boot from: names, sizes and hashes only.
here=$(cd "$(dirname "$0")" && pwd)
to() { perl -e 'alarm shift; exec @ARGV' "$@"; }
list() { find "$@" -type f -exec stat -f '%z %Sp %Su %N' {} + 2>&1; }
echo "== host"; sw_vers; uname -v; csrutil status; csrutil authenticated-root status; sysctl -n hw.model machdep.cpu.brand_string hw.ncpu hw.memsize; sysctl kern.hv_vmm_present kern.osproductversion kern.bootargs hw.target 2>&1
mount | head -20
echo "== kernels"
ls -laO /System/Library/Kernels /System/Library/KernelCollections /System/Library/Caches/com.apple.kernelcaches 2>&1
for f in /System/Library/Kernels/* /System/Library/KernelCollections/*; do [ -f "$f" ] && { [ -r "$f" ] && echo "readable $(shasum -a 256 "$f")" || echo "root only: $f"; file -b "$f" | head -2; }; done
echo "== Preboot, and what in it holds a kernel"
P=/System/Volumes/Preboot; sudo ls -laO $P; sudo find $P -maxdepth 6 -not -path '*/Cryptexes/*/System/*' 2>/dev/null | head -150
sudo find $P \( -iname '*kernel*' -o -name '*.im4p' -o -name '*.img4' -o -name 'BuildManifest*' -o -name '*.trustcache' -o -iname '*devicetree*' \) -not -path '*/Cryptexes/*/System/Library/Frameworks/*' -type f -exec stat -f '%z %Sp %N' {} + 2>/dev/null | head -80
for f in $(sudo find $P -name 'kernelcache*' -type f 2>/dev/null | head -4); do echo "$f"; sudo head -c 120 "$f" | xxd | head -5; done
for k in /System/Library/KernelCollections/*.kc; do echo "-- $k"; python3 "$here/kcinfo.py" "$k" virtio filesystems IOStorageFamily Networking AppleVMX vmnet paravirt hyperv AppleACPI IOPCI SMC FileSystemDriver DiskImages BSDClient pthread corecrypto CoreStorage; done
echo "== kernels for VMs"
find /System/Library /Library -maxdepth 5 -iname '*vmapple*' -o -maxdepth 5 -iname '*vma2*' -o -maxdepth 5 -iname '*VirtualPlatform*' 2>/dev/null | head -20
for f in /System/Library/Kernels/kernel*; do echo "$f: $(strings -a "$f" 2>/dev/null | grep -m1 'Darwin Kernel Version')"; lipo -archs "$f" 2>/dev/null; done
ls /System/Library/Extensions | grep -iE 'virt|paravirt|hfs|apfs|vma|AppleVM|IONetworking'
ls /System/Library/Frameworks/Virtualization.framework/Versions/A/Resources 2>&1 | head -40
echo "== kmutil can make a collection from the host's files"
work=$(mktemp -d)
for v in release release.vmapple; do
  n=${v#release}; k=/System/Library/Kernels/kernel$n; [ "$v" = release.vmapple ] && k=/System/Library/Kernels/kernel.release.vmapple
  [ -f "$k" ] || { echo "no $k"; continue; }
  a=$([ "$(uname -m)" = arm64 ] && echo arm64e || echo x86_64)
  echo "-- $k $a"; ( time to 300 kmutil create -n boot -a "$a" -B "$work/$v.kc" -k "$k" -V "${v%%.*}" --repository /System/Library/Extensions -z ) 2>&1 | tail -15
  [ -f "$work/$v.kc" ] && { stat -f '%z' "$work/$v.kc"; python3 "$here/kcinfo.py" "$work/$v.kc" virtio filesystems VirtualPlatform; }
done; rm -rf "$work"
echo "== library cache"
for d in /System/Library/dyld /System/Cryptexes/OS/System/Library/dyld /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; do echo "$d"; ls -laO $d 2>&1; done
ls -la /System/Cryptexes /System/Volumes/Preboot/Cryptexes 2>&1; sudo find /System/Volumes/Preboot/Cryptexes /private/preboot -name '*.dmg' -exec stat -f '%z %N' {} + 2>/dev/null | head
to 60 ls -R /System/Cryptexes/OS/ 2>/dev/null | wc -l
echo "== sizes on disk in MB"
to 240 sudo du -xm -d 1 /System/Library /usr /bin /sbin /private/etc 2>/dev/null | sort -rn | head -30
echo "== files a base would list, and how long the list takes"
for d in "/bin /sbin /usr" "/bin /sbin /usr /System/Library/CoreServices /System/Library/Frameworks /System/Library/PrivateFrameworks" "/System /usr /bin /sbin"; do
  ( time to 400 find -x $d -print0 2>/dev/null | tr '\0' '\n' | wc -l ) 2>&1 | grep -E '[0-9]' | tr '\n' ' '; echo "$d"
done
echo "unreadable to a normal user under /bin /sbin /usr /System/Library: $(to 400 find -x /bin /sbin /usr /System/Library -type f ! -perm -004 2>/dev/null | wc -l)"
find -x /bin /sbin /usr /System/Library -type f ! -perm -004 2>/dev/null | head -20
echo "compressed: $(to 200 find -x /bin /sbin /usr -type f -flags +compressed 2>/dev/null | wc -l) of $(find -x /bin /sbin /usr -type f | wc -l) in /bin /sbin /usr"
echo "names outside ASCII: $(find -x /System /usr /bin /sbin 2>/dev/null | LC_ALL=C grep -c '[^ -~]')"
echo "== recovery on this Mac"
diskutil list | grep -E 'Recovery|Update|VM|Preboot|disk[0-9]+ '
dev=$(diskutil list | awk '/ Recovery / {print $NF; exit}')
if [ -n "$dev" ] && sudo perl -e 'alarm shift; exec @ARGV' 60 diskutil mount -mountOptions nobrowse,rdonly "$dev" > /dev/null 2>&1; then
  mp=$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')
  sudo find "$mp" -maxdepth 5 -type f -exec stat -f '%z %N' {} + | head -60
  sudo find "$mp" -maxdepth 4 -name SystemVersion.plist -exec plutil -p {} \;
  sudo diskutil unmount "$dev" > /dev/null
fi
echo "== whole disk readable read-only as root?"
root=$(diskutil info -plist / | plutil -extract ParentWholeDisk raw -); store=$(diskutil list internal physical | head -8); echo "$root"; echo "$store"
sudo dd if="/dev/r$root" bs=4096 count=1 2>&1 | wc -c; diskutil info / | grep -E 'Encrypted|FileVault|Sealed|Snapshot|Device Node'
