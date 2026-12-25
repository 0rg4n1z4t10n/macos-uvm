#!/bin/bash
# Does Apple's recovery system of a macOS up to 10.15 have what our guest programs and tests use? old-check.sh VERSION
# old-imports.txt: the outside functions of vmm/guest's build/old programs (llvm-nm -u).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); v=$1
. "$here/unpack-recovery.sh"
grep -A1 -E "ProductVersion<|ProductBuildVersion<" "$root/System/Library/CoreServices/SystemVersion.plist" | grep string
git -C "$here" fetch -q --no-tags --depth 1 origin "$(cat "$here/../vmm-ref")" && git -C "$here" show FETCH_HEAD:vmm/tools/unpack-kernel.py > unpack-kernel.py || exit 1
kernel=$(python3 -I "$here/find-kernel.py" "$root") && python3 -I unpack-kernel.py "$kernel" kernel.raw
for id in com.apple.driver.AppleIntel8254XEthernet com.apple.driver.AppleAHCIPort com.apple.iokit.IOAHCIBlockStorage com.apple.driver.Apple16X50Serial \
  com.apple.driver.AppleVirtIO com.apple.filesystems.hfs.kext com.apple.filesystems.apfs com.apple.driver.AppleACPIPlatform com.apple.iokit.IONetworkingFamily; do
  in=no; [ -f kernel.raw ] && grep -aq "<string[^>]*>$id</string>" kernel.raw && in=yes
  file=$(grep -rl --include=Info.plist "<string>$id</string>" "$root/System/Library/Extensions" "$root/System/Library/Filesystems" 2> /dev/null | head -1)
  echo "DRIVER $id: in the kernel file $in; as a file ${file:+${file#"$root"}}"
done
for f in /bin/sh /bin/cat /bin/cp /bin/sync /bin/sleep /usr/bin/uname /usr/bin/curl /usr/lib/dyld /usr/lib/libSystem.B.dylib /sbin/launchd /sbin/mount_hfs /sbin/mount /System/Library/dyld /private/var/tmp /private/etc /etc /var /tmp /Volumes /dev; do
  p=$root$f; if [ -L "$p" ]; then t="link to $(readlink "$p")"; elif [ -d "$p" ]; then t=folder; elif [ -f "$p" ]; then t="$(stat -c %s "$p") bytes"; else t=MISSING; fi; echo "FILE $f: $t"; done
nm=$(ls /usr/bin/llvm-nm* | sort -V | tail -1)
find "$root/usr/lib/system" "$root/usr/lib/libSystem.B.dylib" "$root/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit" "$root/usr/lib/dyld" -type f -print0 2> /dev/null |
  xargs -0 -n1 "$nm" -gU --arch=x86_64 2> nm.err | awk '{print $NF}' | sort -u > exported
echo "EXPORTS $(wc -l < exported) names; $(head -2 nm.err | tr '\n' ' ')"
comm -23 <(sort -u "$here/old-imports.txt") exported | sed 's/^/MISSING FUNCTION /'
