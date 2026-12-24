# Sourced after lib.sh by the scripts that compare hfs/disk.img with apfs.cdr (004.sh makes both, and kit/). one hfs-TAG or one apfs-TAG: one start.
export UVM_VMM_TRIM=1 UVM_VMM_DROP_CLASSES="IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*" UVM_VMM_PAGE_CHUNK=1 UVM_VMM_PAGES_LATER=5000 UVM_VMM_MARKS=1
export UVM_VMM_WATCH=pmap_initialized,gIOCatalogue,kernelcache_uuid_valid,real_ncpus,kernproc,nbuf_headers,rootdev,rootvp,rootvnode
one() {
  local disk=apfs.cdr dir=vm-$1; [ "${1%%-*}" = hfs ] && disk=hfs/disk.img
  mkdir -p "$dir"; cp kit/boot.kc "$dir/"
  if [ "${1%%-*}" = hfs ]; then sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' hfs/image.json | head -1; else cat kit/boot-uuid; fi > "$dir/boot-uuid"
  boot "$1" "$B/direct-boot.sh" "$disk" "$dir"; steps "$1"
}
