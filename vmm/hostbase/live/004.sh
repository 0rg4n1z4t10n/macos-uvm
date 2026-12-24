# Does an HFS+ root start sooner than APFS? The same recovery files both ways, taken in turns, four starts.
# Also how long hostfs takes to make that disk, against repack.sh and mkrecovery.sh (002's output).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"
now > t; sudo env ROOT="$PWD/mnt" KERNEL="$PWD/mnt/System/Library/KernelCollections/BootKernelExtensions.kc" "$H/hostbase.sh" image hfs recovery
sudo chown -R "$(id -u)" hfs; sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null
cmp hfs/boot.kc vm-rec/boot.kc | head -1
hfs() { NETKEY=$KEY "$H/hostbase.sh" boot hfs "$VMDIR"; }
apfs() { NETKEY=$KEY "$B/direct-boot.sh" rec.cdr "$VMDIR"; }
boot hfs-1 hfs; guest hfs-1 'mount; cat /var/run/uvm-init.txt'; down hfs-1
boot apfs-1 apfs; guest apfs-1 'cat /var/run/uvm-init.txt'; down apfs-1
boot hfs-2 hfs; down hfs-2
boot apfs-2 apfs; down apfs-2
