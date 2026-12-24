# Sourced after lib.sh by the scripts that compare hfs/disk.img with apfs.cdr of the same recovery files.
# HFS names another folder for the first. both_disks makes them, and the kernel for both in kit/; one hfs-TAG or one apfs-TAG is one start, with the kernel in KIT (kit).
both_disks() {
  "$B/get-basesystem.sh"
  PID1=uvm EARLY='' JOB="agent net dns" UNCOMPRESS=${REPACK-System/Library/dyld usr/lib/dyld} INSPECT=0 "$W/vmm/recovery/mkrecovery.sh" BaseSystem.cdr apfs.cdr facts.txt | grep mkrecovery
  VMM_CORE=/usr/bin/true "$B/direct-boot.sh" apfs.cdr kit > /dev/null; cat kit/boot-uuid
  dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
  vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
  mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"
  grep -A1 ProductVersion mnt/System/Library/CoreServices/SystemVersion.plist | tail -1; ls -l mnt/System/Library/dyld
  sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" "$H/hostbase.sh" image hfs recovery || { sudo umount "$PWD/mnt"; hdiutil detach "$dev"; return 1; }
  sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null; sudo chown -R "$(id -u)" hfs
  cmp hfs/boot.kc kit/boot.kc && echo "one kernel for both"
  ls -ls apfs.cdr hfs/disk.img; time cat apfs.cdr hfs/disk.img > /dev/null
}
export UVM_VMM_TRIM=1 UVM_VMM_DROP_CLASSES="IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*" UVM_VMM_PAGE_CHUNK=1 UVM_VMM_PAGES_LATER=5000 UVM_VMM_MARKS=1
export UVM_VMM_WATCH=pmap_initialized,gIOCatalogue,kernelcache_uuid_valid,real_ncpus,kernproc,nbuf_headers,rootdev,rootvp,rootvnode
one() {
  local disk=apfs.cdr dir=vm-$1; [ "${1%%-*}" = hfs ] && disk=${HFS:-hfs}/disk.img
  mkdir -p "$dir"; ln -sf "$(cd "${KIT:-kit}" && pwd)/boot.kc" "$dir/"
  if [ "${1%%-*}" = hfs ]; then sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' "${HFS:-hfs}/image.json" | head -1; else cat kit/boot-uuid; fi > "$dir/boot-uuid"
  boot "$1" "$B/direct-boot.sh" "$disk" "$dir"; steps "$1"
}
