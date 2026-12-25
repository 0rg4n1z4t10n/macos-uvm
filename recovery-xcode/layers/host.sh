#!/bin/bash
# host.sh: the `offline` step of the three recipes. It runs on the Mac with the VM off, takes nothing but names and sizes
# from the Mac's own Xcode and macOS, and says in $UVM_OUT/plan which disks the image has, in order, one a line with tabs:
#   base EXTRA          recovery's system with the lines of EXTRA (hostfs) added, in place of plain recovery's
#   map NAME SPEC       a read-only disk with the volume NAME, described by SPEC (hostfs)
#   device NAME PATH    a disk of this Mac to be used where it is, read-only
#   work NAME FILE      the writable disk; each VM gets a clone of it. Without one a VM gets uvm's own empty disk
# Env: UVM_OUT (a folder; what it holds is the build's, not the Mac's), UVM_ROOT (where recovery's system is mounted), UVM_VMM (uvm's vmm/ tree),
#   PARTS    what to add: xcode, base, support, runtime, iphone, ioscache (made first if this Mac has none yet)
#   RUNTIME  device (default): the iOS runtime's disk image as macOS has attached it; map: its files as an HFS+ disk
set -euo pipefail
. "$(dirname "$0")/../tools/spec.sh"
VMM=$UVM_VMM out=$UVM_OUT; export VMM ROOT=$UVM_ROOT WORK=uvmwork DEMAND=1
mkdir -p "$out"; : > "$out/plan"
plan() { line "$@" >> "$out/plan"; }
disk() { local name=$1 part; shift; { line volume "$name"; for part in "$@"; do $part; done; } > "$out/$name.spec"; plan map "$name" "$out/$name.spec"; }
guest_part() { guest_scripts /guest; }
runtime_files() { line tree "$(mount | awk -v at="/iOS_$IOS_BUILD\$" '$3 ~ at {print $3; exit}')" / all; line drop /.fseventsd; }
for what in $PARTS; do case $what in
  base) base_extra "$out/base" cache jobs added > "$out/base.extra"; plan base "$out/base.extra" ;;
  xcode) disk uvmxcode xcode_files ;;
  support) disk uvmbuild support_files guest_part ;;
  ioscache) [ -d "$(ios_cache_folder)" ] || xcrun simctl runtime dyld_shared_cache update --all; disk uvmsim ios_cache ;;
  runtime)
    dev=$("$T/runtimedisk.sh")
    if [ "${RUNTIME:-device}" = map ]; then disk ios runtime_files; else plan device ios "$dev"; fi ;;
  iphone)
    OUT=$out DEVICES=$out/devices "$T/iphone.sh"; [ -s "$out/work.dmg" ] || exit 1
    rm -r "$out/devices"; plan work uvmwork "$out/work.dmg" ;;
  *) echo "host.sh: $what?" >&2; exit 64 ;;
esac; done
