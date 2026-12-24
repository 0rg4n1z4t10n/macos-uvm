#!/bin/bash
# Make the benchmark's images in the current folder: images.sh NAME..., each as image-NAME/{disk.img,boot-uuid}, and
# their kernel in kernel.kc and, with our network program's entitlement, kernel-net.kc. bench.py has the settings.
set -euo pipefail
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
here=$W/vmm/bench
build
cc -O2 -o hostbench "$W/vmm/tools/hostbench.c"
"$B/get-basesystem.sh"
kit() { VMM_CORE=/usr/bin/true NETKEY='' "$B/direct-boot.sh" "$1" "$2" > /dev/null; }
kit BaseSystem.cdr kit
cp kit/boot.kc kernel.kc
cp kernel.kc kernel-net.kc; python3 "$W/vmm/guest/netkey.py" kernel-net.kc "$KEY"
for name; do
  t=$(now); mkdir -p "image-$name"
  if [ "$name" = hfs ]; then
    dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
    vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
    mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"
    sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kernel.kc" "$H/hostbase.sh" image hfs recovery
    sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null; sudo chown -R "$(id -u)" hfs
    mv hfs/disk.img "image-$name/disk.img"
    sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' hfs/image.json | head -1 > "image-$name/boot-uuid"
  else
    eval "set -- $("$here/bench.py" image "$name")"
    env "$@" "$W/vmm/recovery/mkrecovery.sh" BaseSystem.cdr "image-$name/disk.img" "facts-$name.txt" | grep mkrecovery
    kit "image-$name/disk.img" "kit-$name"
    cmp "kit-$name/boot.kc" kernel.kc
    cp "kit-$name/boot-uuid" "image-$name/"; rm "kit-$name/boot.kc"
  fi
  echo "$name made in $(python3 -c "print('%.0f' % ($(now) - $t))") s, starts from $(cat "image-$name/boot-uuid")"
done
df -h . | tail -1
