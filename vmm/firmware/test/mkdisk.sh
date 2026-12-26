#!/bin/bash
# mkdisk.sh OUT.img SIZE_MB DIR: a GPT disk whose first partition is a FAT EFI
# system partition holding DIR's contents.
set -euo pipefail
out=$1 mb=$2 dir=$3
rm -f "$out" "$out.fat"; truncate -s "${mb}M" "$out"
sgdisk -n 1:2048:0 -t 1:EF00 -c 1:OPENCORE "$out" >/dev/null
last=$(sgdisk -i 1 "$out" | sed -n 's/^Last sector: \([0-9]*\).*/\1/p')
truncate -s $(( (last - 2047) * 512 )) "$out.fat"
mkfs.vfat -F 32 -s 1 -n OPENCORE "$out.fat" >/dev/null
( cd "$dir" && MTOOLS_SKIP_CHECK=1 mcopy -s -i "$out.fat" ./* :: )
dd if="$out.fat" of="$out" bs=1M seek=1 conv=notrunc status=none
rm -f "$out.fat"
