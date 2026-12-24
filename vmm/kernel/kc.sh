#!/bin/bash
# Take the boot kernel collection out of a uvm recovery disk image, or put one in.
# Usage: kc.sh get IMAGE.cdr OUT.kc | kc.sh put IMAGE.cdr IN.kc
# boot.efi reads it from the Preboot volume.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ "$1" = get ] || [ -s "$3" ] || { echo "no collection: $3"; exit 1; }
op=$1 img=$2 kc=$3 mnt=/tmp/uvm-kcmnt disk=""
cleanup() { sudo umount "$mnt" 2>/dev/null || true; [ -n "$disk" ] && hdiutil detach -force "$disk" >/dev/null 2>&1 || true; }
trap cleanup EXIT
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$img" | awk 'NR==1 {print $1}')
vol=$(python3 "$here/../recovery/volumes.py" "$disk" | awk -F'\t' '$2 == "Preboot" {print $1; exit}')
sudo mkdir -p "$mnt"
sudo mount -t apfs $([ "$op" = get ] && echo "-o rdonly") "/dev/$vol" "$mnt"
f=$(sudo find "$mnt" -path "*/boot/System/Library/KernelCollections/BootKernelExtensions.kc" | head -1)
case $op in
  get) sudo cp "$f" "$kc"; sudo chmod a+rw "$kc"; echo "$f" | sed -E "s|^$mnt/([^/]+)/.*|\1|" > "$(dirname "$kc")/boot-uuid" ;;
  put) sudo rm -f "$f"; sudo cp "$kc" "$f"; sudo chmod 644 "$f"; ls -la "$(dirname "$f")"/ 2>/dev/null || sudo ls -la "$(dirname "$f")" ;;
esac
