# Does an HFS+ root start sooner than APFS? The same recovery files and the same kernel both ways, taken in turns, five starts each.
# Stands alone. Settings: direct-boot.sh's, plus the shorter driver list and small page steps (vmm/kernel/settings.sh: trim, chunk).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
build || exit 1
"$B/get-basesystem.sh"
PID1=uvm EARLY='' JOB="agent net dns" UNCOMPRESS="System/Library/dyld usr/lib/dyld" INSPECT=0 "$W/vmm/recovery/mkrecovery.sh" BaseSystem.cdr apfs.cdr facts.txt | grep mkrecovery
VMM_CORE=/usr/bin/true "$B/direct-boot.sh" apfs.cdr kit > /dev/null; cat kit/boot-uuid
dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"
sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" "$H/hostbase.sh" image hfs recovery || { sudo umount "$PWD/mnt"; hdiutil detach "$dev"; exit 1; }
sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null; sudo chown -R "$(id -u)" hfs
cmp hfs/boot.kc kit/boot.kc && echo "one kernel for both"
ls -ls apfs.cdr hfs/disk.img; time cat apfs.cdr hfs/disk.img > /dev/null

export UVM_VMM_TRIM=1 UVM_VMM_DROP_CLASSES="IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*" UVM_VMM_PAGE_CHUNK=1 UVM_VMM_PAGES_LATER=5000 UVM_VMM_MARKS=1
export UVM_VMM_WATCH=pmap_initialized,gIOCatalogue,kernelcache_uuid_valid,real_ncpus,kernproc,nbuf_headers,rootdev,rootvp,rootvnode
one() {
  local disk=apfs.cdr dir=vm-$1; [ "${1%%-*}" = hfs ] && disk=hfs/disk.img
  mkdir -p "$dir"; cp kit/boot.kc "$dir/"
  if [ "${1%%-*}" = hfs ]; then sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' hfs/image.json | head -1; else cat kit/boot-uuid; fi > "$dir/boot-uuid"
  boot "$1" "$B/direct-boot.sh" "$disk" "$dir"; steps "$1"
}
BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1" one hfs-log
[ -s vm-hfs-log/ready.json ] || { down hfs-log; exit 1; }
guest hfs-log 'mount; df -m /; sysctl kern.dyld_flags; cat /var/run/uvm-init.txt'; down hfs-log
for r in 1 2 3 4 5; do
  if ((r % 2)); then pair="hfs apfs"; else pair="apfs hfs"; fi
  for k in $pair; do one $k-$r; down $k-$r; rm -f "vm-$k-$r/boot.kc"; done
  python3 "$W/vmm/kernel/steps.py" log apfs hfs < log/rows.txt
done
