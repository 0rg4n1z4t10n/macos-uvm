#!/bin/bash
# mkdisk.sh SRCDIR OUT.img NAME SIZE: a raw GPT disk image with one HFS+
# (journaled) volume NAME holding SRCDIR, for uvm-vmm.
set -euo pipefail
src=$1 out=$2 name=$3 size=${4:-4g}
rm -f "$out" "${out%.*}.cdr"
hdiutil create -quiet -fs JHFS+ -volname "$name" -size "$size" -layout GPTSPUD -format UDTO -srcfolder "$src" "${out%.*}"
[ "${out%.*}.cdr" = "$out" ] || mv "${out%.*}.cdr" "$out"
echo "mkdisk: $out, $size"
