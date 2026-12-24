#!/bin/bash
# Put the guest programs of vmm/guest/build into an existing recovery image made with PID1=uvm: guestput.sh IMAGE.cdr
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) mnt=/tmp/uvm-guestput
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$1" | awk 'NR==1 {print $1}')
trap 'sudo umount "$mnt" 2>/dev/null || true; hdiutil detach -force "$disk" > /dev/null' EXIT
vol=$(python3 "$here/../recovery/volumes.py" "$disk" | awk -F'\t' '$2 != "Preboot" && $2 != "Recovery" && $2 != "VM" && $2 != "Update" {print $1; exit}')
sudo mkdir -p "$mnt"; sudo mount -t apfs "/dev/$vol" "$mnt"
for f in uvm-init uvm-net uvm-ifname.dylib lookup resident; do sudo install -m 755 -o root -g wheel "$here/../guest/build/$f" "$mnt/usr/local/uvm/"; done
sudo install -m 755 -o root -g wheel "$here/../guest/build/uvm-init" "$mnt/sbin/launchd"
