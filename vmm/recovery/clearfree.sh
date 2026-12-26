#!/bin/bash
# Fill the free space of a boot disk with zeros, so that packing it doesn't pack deleted files: clearfree.sh IMAGE.cdr. Needs sudo.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/mount.sh"
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$1" | awk 'NR==1 {print $1}')
trap 'sudo umount "$m" 2> /dev/null; hdiutil detach "$d" > /dev/null; rmdir "$m"' EXIT
v=$(python3 "$here/volumes.py" "$d" | awk -F'\t' '$2 != "Preboot" && $2 != "Recovery" && $2 != "VM" && $2 != "Update" {print $1; exit}')
mount_volume nobrowse "$v" "$m"
sudo dd if=/dev/zero of="$m/.zeros" bs=1m 2> /dev/null || true
sync; sudo rm "$m/.zeros"; sync
