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
work=$(mktemp -d); make=(kmutil create -n boot --allow-missing-kdk --repository /System/Library/Extensions)
if [ "$(uname -m)" = arm64 ]; then
  k=/System/Library/Kernels/kernel.release.vmapple
  for t in AppleVirtIO AppleVirtIOStorage AppleVirtualPlatform HFS apfs IONetworkingFamily AppleImage4 AppleMobileFileIntegrity; do
    f=$(find /System/Library/Extensions/$t.kext -type f \( -path '*/MacOS/*' -o -maxdepth 1 -name $t \) | head -1); echo "$t: ${f:-no program} $([ -n "$f" ] && { stat -f %z "$f"; lipo -archs "$f"; } | tr '\n' ' ')"
  done
  # The drivers of this Mac's own collection. GitHub's Macs with Apple silicon are VMs, so theirs is the one for VMs.
  own=$(sudo find $P/*/boot -name kernelcache | head -1)
  [ -n "$own" ] && sudo python3 -c 'import sys; d = open(sys.argv[1], "rb").read(); at = d.index(b"bvx"); open(sys.argv[2], "wb").write(d[at:d.index(b"bvx$", at) + 4])' "$own" "$work/own.lzfse" &&
    compression_tool -decode -a lzfse -i "$work/own.lzfse" -o "$work/own.kc" && python3 "$here/kcinfo.py" "$work/own.kc" . | tee "$work/own.txt" | cut -c1-9000
  tail -1 "$work/own.txt" | tr ' ' '\n' | grep -v '^$\|^com.apple.kernel$' > "$work/names.txt"
  try() { local n=$1; shift; echo "-- $n"; ( time to 300 "${make[@]}" -a arm64e -k "$k" -B "$work/$n.kc" "$@" ) 2>&1 | cut -c1-1500 | tail -25
    [ -f "$work/$n.kc" ] && { stat -f '%z bytes' "$work/$n.kc"; file -b "$work/$n.kc" | cut -c1-120; python3 "$here/kcinfo.py" "$work/$n.kc" virtio filesystems VirtualPlatform; }; }
  try all -V release.vmapple; try all-release -V release
  [ -s "$work/names.txt" ] && try same -V release --explicit-only $(sed 's/^/-b /' "$work/names.txt")
else
  ( time to 300 "${make[@]}" -a x86_64 -k /System/Library/Kernels/kernel -B "$work/boot.kc" -V release ) 2>&1 | cut -c1-1500 | tail -15; ls -l "$work"
fi
sudo rm -rf "$work"
echo "== library cache"
for d in /System/Library/dyld /System/Cryptexes/OS/System/Library/dyld /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; do echo "$d"; ls -laO $d 2>&1; done
ls -la /System/Cryptexes /System/Volumes/Preboot/Cryptexes 2>&1; sudo find /System/Volumes/Preboot/Cryptexes /private/preboot -name '*.dmg' -exec stat -f '%z %N' {} + 2>/dev/null | head
to 60 ls -R /System/Cryptexes/OS/ 2>/dev/null | wc -l
echo "== sizes on disk in MB"
to 240 sudo du -xm -d 1 /System/Library /usr /bin /sbin /private/etc 2>/dev/null | sort -rn | head -30
echo "== files a base would list, and how long the list takes"
for d in "/bin /sbin /usr" "/bin /sbin /usr /System/Library/CoreServices /System/Library/Frameworks /System/Library/PrivateFrameworks"; do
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
