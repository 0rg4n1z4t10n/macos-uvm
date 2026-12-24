#!/bin/bash
# Sourced by live scripts after direct.sh: single changes on top of everything that scripts 463 to 466 time, on Apple's shipped collection.
# Process 1 takes a second longer from exec to main with the memory arguments (3.2 s against 2.1): which of them costs that?
# nonbuf: without nbuf=1024; nodelay: without the later page structs; now: the rest of the page structs beside process 1.
# slots: 4 command slots per disk instead of 32. fix: the kexts' chained pointers done by kcboot. x2dl: the VMM's x2APIC, TSC deadlines.
# The other names are collections that kcdrop.py makes from the shipped one by leaving drivers out of its property lists.
drop() {
  [ -f "$main/kc/drop-$1.kc" ] && return
  cat "$K/sets/$1.txt" "$K/sets/extra.txt" > "$main/kc/keep.txt"; python3 "$K/kcdrop.py" "$main/kc/image.kc" "$main/kc/drop-$1.kc" --keep "$main/kc/keep.txt"
}
try() {
  case $1 in
    refa) quick image "refa-$2" ;;
    nonbuf) quick image "nonbuf-$2" BOOT_ARGS="${quick/ nbuf=1024/}" ;;
    nodelay) quick image "nodelay-$2" BOOT_ARGS="serial=0 nbuf=1024 keepsyms=1" ;;
    now) quick image "now-$2" UVM_VMM_PAGES_LATER=0 ;;
    slots) quick image "slots-$2" UVM_VMM_AHCI_SLOTS=4 ;;
    fix) quick image "fix-$2" UVM_VMM_FIXUPS=1 ;;
    x2dl) quick image "x2dl-$2" VMM_FLAGS="-W -x" UVM_VMM_TSC_DEADLINE=1 ;;
    all) quick image "alldrivers-$2" ;;
    *) drop "$1"; quick "drop-$1" "$1-$2" ;;
  esac
}
