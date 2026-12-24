#!/bin/bash
# Sourced by live scripts after direct.sh: settings for boots of Apple's shipped collection.
# plain: as shipped. refa: everything that scripts 463 to 466 of run 51563408947 timed together.
# new: refa without nbuf=1024, which seems to make process 1 a second slower (exec to main 3.1 s against 2.0). The next five are new and one change more.
# chunk: 16 MB of page structs instead of 1 GB at a time when a driver asks for contiguous memory (small_page_chunks in kcboot.c).
# ahci: the disks on AHCI instead of virtio-blk. slots: that with 4 command slots per disk instead of 32.
# link: kcboot leaves __LINKEDIT out, so there is nothing to free (without keepsyms=1).
# trim: entries for matching devices that this VM can't have, and keys the kernel doesn't read, taken out of the kext list (linux/KEXT-LIST.md). best: chunk, link and trim.
# low: best with 512 MB below 4 GB instead of 3, so max_valid_dma_addr isn't needed. early: best with APFS's container not waiting for BSD's start.
# small: best with smaller tables for vnodes and file events, and without the Xsan partition driver (linux/DISK-WAIT.md).
# hash: best with an eighth of the buckets in the table that finds an object's pages, 0.5 instead of 4 MB. nbuf: best with 4096 buffer headers.
# more: best, hash and low in one.
# rtc: best with 128 bytes of clock memory instead of 256 (linux/PCI.md).
# tscd: best with the timer set by one TSC deadline instead of three accesses to the APIC's page. x2APIC stays off.
# now: best with the rest of the page structs beside process 1 instead of 5 s later.
# apple, ours: new with 79 drivers and Apple's kernel from the debug kit, or our own (ours.sh; lto: with link-time optimization).
# cpus: after a build of the VMM, a boot of best that shows whether all processors can be created before the first one runs; if not, back to the old way.
# The other names are collections that kcdrop.py makes from the shipped one by leaving drivers out of its property lists.
export UVM_VMM_DROP_CLASSES="IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*"
[ -f "$main/late-cpus" ] && export UVM_VMM_LATE_CPUS=1
ahci="OCDEV=ahci-hd RECDEV=ahci-hd DATADEV=ahci-hd"
best() { local kc=$1 tag=$2; shift 2; quick "$kc" "$tag" UVM_VMM_PAGE_CHUNK=1 UVM_VMM_LINKEDIT=0 UVM_VMM_TRIM=1 BOOT_ARGS="${quick/ keepsyms=1/}" "$@"; }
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
    ahci) quick image "ahci-$2" $ahci ;;
    slots) quick image "slots-$2" $ahci UVM_VMM_AHCI_SLOTS=4 ;;
    link) quick image "link-$2" UVM_VMM_LINKEDIT=0 BOOT_ARGS="${quick/ keepsyms=1/}" ;;
    trim) quick image "trim-$2" UVM_VMM_TRIM=1 ;;
    best) best image "best-$2" ;;
    low) best image "low-$2" UVM_VMM_LOWMEM=512 BOOT_ARGS="serial=0 delay_above_gb=1" ;;
    early) best image "early-$2" UVM_VMM_EARLY_CLASSES=AppleAPFSContainerScheme ;;
    small) best image "small-$2" UVM_VMM_DEFAULTS="kern.maxvnodes=20000 kern.maxkfsevents=512" UVM_VMM_DROP_DRIVERS=com.apple.driver.AppleXsanScheme ;;
    hash) best image "hash-$2" UVM_VMM_SET=vm_page_bucket_count=131072 ;;
    nbuf) best image "nbuf-$2" BOOT_ARGS="${quick/ keepsyms=1/} nbuf=4096" ;;
    more) best image "more-$2" UVM_VMM_SET=vm_page_bucket_count=131072 UVM_VMM_LOWMEM=512 BOOT_ARGS="serial=0 delay_above_gb=1" ;;
    rtc) best image "rtc-$2" UVM_VMM_SMALL_RTC=1 ;;
    tscd) best image "tscd-$2" UVM_VMM_TSC_DEADLINE=1 ;;
    now) best image "now-$2" UVM_VMM_PAGES_LATER=0 ;;
    apple) quick apple-loaded "apple-$2" ;;
    ours) quick serial-loaded "ours-$2" ;;
    lto) quick lto-loaded "lto-$2" ;;
    cpus) best image "cpus-$2"; [ -s vm/ready.json ] || { touch "$main/late-cpus"; export UVM_VMM_LATE_CPUS=1; } ;;
    all) best image "alldrivers-$2" ;;
    *) drop "$1"; best "drop-$1" "$1-$2" ;;
  esac
}
