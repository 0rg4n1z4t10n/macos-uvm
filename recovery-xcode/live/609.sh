# The iOS runtime's disk shows no partition in the VM: how it looks here and there.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
d=$("$T/runtimedisk.sh"); diskutil list "$d"; diskutil info "$d" | grep -iE "block size|content|virtual|disk size|read-only|image"; hdiutil info | grep -B12 "$d" | grep -E "image-path|image-type|blocksize|autodiskmount" | head
for o in 0 512 4096; do sudo dd if="${d/disk/rdisk}" bs=4096 count=2 2> /dev/null | xxd -s $o -l 48; done
up all "$d:ro" xcode/disk.map; g 'cat /var/run/uvm-disks.log; ioreg -rw0 -c AppleVirtIOBlockStorageDevice -l | grep -E "Block Size|\"Size\"|BSD Name|Content\"|Partition" | cut -c1-160; dd if=/dev/disk1 bs=4096 count=1 2>/dev/null | od -A d -t x1 | sed -n "1p;33,34p"; dmesg | grep -i disk | tail'; down
