#!/bin/bash
# In images.sh's place for test.sh: files that hold their own names.
set -eu
for name; do
  mkdir -p "image-$name"; echo "$name" > "image-$name/disk.img"
  if [[ "$name" = hfs* ]]; then echo "media=$name"; else echo "UUID-$name"; fi > "image-$name/boot-uuid"
done
echo plain > kernel.kc; echo net > kernel-net.kc; : > BaseSystem.cdr
printf '#!/bin/sh\n[ "$1" != -t ] || { echo 120; exit; }\necho "hostbench: first touch 1 GiB 500 ms, memset 1 GiB 40 ms, 300M multiply-adds 570 ms, read 512 MB uncached 700 ms"\n' > hostbench
chmod +x hostbench
