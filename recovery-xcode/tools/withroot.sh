#!/bin/bash
# withroot.sh ROOT.raw COMMAND...: mount a recovery root writable on
# /tmp/uvm-root, run COMMAND, unmount it.
set -uo pipefail
raw=$1 d=/tmp/uvm-root; shift
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$raw" | awk 'NR==1 {print $1}')
cont=$(diskutil info "$(diskutil list "$disk" | awk '/Apple_APFS/ {print $NF; exit}')" | awk '/APFS Container:/ {print $NF}')
vol=$(diskutil list "$cont" | awk '/Base System/ {print $NF; exit}')
mkdir -p "$d"; sudo mount -t apfs -o nobrowse,owners "/dev/$vol" "$d" || exit 1
"$@"; rc=$?
sudo umount "$d" || sudo umount -f "$d"; hdiutil detach "$disk" > /dev/null
exit $rc
