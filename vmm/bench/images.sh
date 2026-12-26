#!/bin/bash
# Make the benchmark's images in the current folder: images.sh NAME..., each as image-NAME/{disk.img,boot-uuid}, and
# their kernel in kernel.kc and, with our network program's entitlement, kernel-net.kc. bench.py has the settings.
set -euo pipefail
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
here=$W/vmm/bench
build
cc -O2 -o hostbench "$W/vmm/tools/hostbench.c"
cc -O2 -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"
"$B/get-basesystem.sh"
warm=$W/vmm/guest/warm/$(sw_vers -buildVersion).txt; [ -f "$warm" ] || warm=""
kit() { VMM_CORE=/usr/bin/true NETKEY='' "$B/direct-boot.sh" "$1" "$2" > /dev/null; }
kit BaseSystem.cdr kit
cp kit/boot.kc kernel.kc
cp kernel.kc kernel-net.kc; python3 "$W/vmm/guest/netkey.py" kernel-net.kc "$KEY"
names=("$@")
for name in "${names[@]}"; do
  t=$(now); mkdir -p "image-$name"
  eval "set -- $("$here/bench.py" image "$name")"
  if [[ "$name" = hfs* ]]; then
    ln -f BaseSystem.cdr "image-$name/"; env "$@" "$B/mkbase.sh" "image-$name"
    cmp "image-$name/boot.kc" kernel.kc
  else
    env ${warm:+WARM="$warm"} "$@" "$W/vmm/recovery/mkrecovery.sh" BaseSystem.cdr "image-$name/disk.img" "facts-$name.txt" | grep mkrecovery
    kit "image-$name/disk.img" "kit-$name"
    cmp "kit-$name/boot.kc" kernel.kc
    cp "kit-$name/boot-uuid" "image-$name/"; rm "kit-$name/boot.kc"
  fi
  echo "$name made in $(python3 -c "print('%.0f' % ($(now) - $t))") s, starts from $(cat "image-$name/boot-uuid")"
done
df -h . | tail -1
