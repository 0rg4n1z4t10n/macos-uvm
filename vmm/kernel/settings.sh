#!/bin/bash
# Sourced by live scripts after direct.sh: settings for boots of Apple's shipped collection.
# plain: as shipped. refa: everything that scripts 463 to 466 of run 51563408947 timed together.
# new: refa without nbuf=1024, which seems to make process 1 a second slower (exec to main 3.1 s against 2.0). The next five are new and one change more.
# chunk: 16 MB of page structs instead of 1 GB at a time when a driver asks for contiguous memory (small_page_chunks in kcboot.c).
# vblk: all disks on virtio-blk instead of AHCI. slots: 4 command slots per AHCI disk instead of 32.
# link: kcboot leaves __LINKEDIT out, so there is nothing to free (without keepsyms=1).
# trim: object numbers that nothing refers to taken out of the kext list. best: chunk, vblk, link and trim.
# now: best with the rest of the page structs beside process 1 instead of 5 s later.
# The other names are collections that kcdrop.py makes from the shipped one by leaving drivers out of its property lists.
virtio="OCDEV=virtio-blk RECDEV=virtio-blk DATADEV=virtio-blk VMM_FLAGS=-W"
best() { local kc=$1 tag=$2; shift 2; quick "$kc" "$tag" UVM_VMM_PAGE_CHUNK=1 $virtio UVM_VMM_LINKEDIT=0 UVM_VMM_TRIM=1 BOOT_ARGS="${quick/ keepsyms=1/}" "$@"; }
drop() {
  [ -f "$main/kc/drop-$1.kc" ] && return
  cat "$K/sets/$1.txt" "$K/sets/extra.txt" > "$main/kc/keep.txt"; python3 "$K/kcdrop.py" "$main/kc/image.kc" "$main/kc/drop-$1.kc" --keep "$main/kc/keep.txt"
}
try() {
  case $1 in
    plain) direct image "plain-$2" ;;
    refa) quick image "refa-$2" BOOT_ARGS="$quick nbuf=1024" ;;
    new) quick image "new-$2" ;;
    chunk) quick image "chunk-$2" UVM_VMM_PAGE_CHUNK=1 ;;
    vblk) quick image "vblk-$2" $virtio ;;
    slots) quick image "slots-$2" UVM_VMM_AHCI_SLOTS=4 ;;
    link) quick image "link-$2" UVM_VMM_LINKEDIT=0 BOOT_ARGS="${quick/ keepsyms=1/}" ;;
    trim) quick image "trim-$2" UVM_VMM_TRIM=1 ;;
    best) best image "best-$2" ;;
    now) best image "now-$2" UVM_VMM_PAGES_LATER=0 ;;
    all) best image "alldrivers-$2" ;;
    *) drop "$1"; best "drop-$1" "$1-$2" ;;
  esac
}
