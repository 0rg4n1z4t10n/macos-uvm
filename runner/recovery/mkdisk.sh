#!/bin/bash
# mkdisk.sh SRCDIR OUT.img NAME SIZE: a raw GPT disk image with one HFS+
# (journaled) volume NAME holding SRCDIR. Sparse, so SIZE costs nothing until
# written; faster and steadier than hdiutil create -srcfolder.
set -euo pipefail
src=$1 out=$2 name=$3 size=${4:-8g}
rm -f "$out"; mkfile -n "$size" "$out"
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$out" | awk 'NR==1 {print $1}')
trap 'hdiutil detach -force "$disk" > /dev/null 2>&1 || true' EXIT
diskutil partitionDisk "$disk" GPT JHFS+ "$name" 100% > /dev/null
part=$(diskutil list "$disk" | awk '/Apple_HFS/ {print $NF; exit}')
mp=$(mktemp -d); diskutil mount -nobrowse -mountPoint "$mp" "$part" > /dev/null
sudo ditto "$src" "$mp"
sync; mdutil -i off "$mp" > /dev/null 2>&1 || true
diskutil unmount "$mp" > /dev/null 2>&1 || diskutil unmount force "$mp" > /dev/null
hdiutil detach "$disk" > /dev/null 2>&1 || hdiutil detach -force "$disk" > /dev/null; trap - EXIT
echo "mkdisk: $out ($(du -h "$out" | cut -f1) used of $size)"
