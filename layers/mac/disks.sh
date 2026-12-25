#!/bin/bash
# disks.sh OUT.tar.gz, on Linux: the empty HFS+ disks for a Mac session, NAME.img each. Made on the Mac, they have to be let go by its own disk
# services first, which often fails ("Resource busy"), and a VM can't open a disk that the Mac still holds. Needs hfsprogs and gdisk.
set -euo pipefail
out=$(cd "$(dirname "$1")" && pwd)/$(basename "$1") work=$(mktemp -d)
while read -r name mb; do
  img=$work/$name.img part=$work/part
  truncate -s "${mb}M" "$img"
  sgdisk -n 1:2048:0 -t 1:AF00 -c "1:$name" "$img" > /dev/null
  truncate -s "$((mb - 2))M" "$part"
  mkfs.hfsplus -v "$name" "$part" > /dev/null
  fsck.hfsplus -fn "$part" > /dev/null 2>&1 || { echo "$name: not sound" >&2; exit 1; }
  dd if="$part" of="$img" bs=1M seek=1 conv=notrunc,sparse status=none
  rm "$part"
  sgdisk -v "$img" | grep -q "No problems found"
done <<'SIZES'
basics 64
git 256
node 512
python 512
cc 1024
go 512
rust 1024
homebrew 512
java 512
cmake 512
ruby 512
cocoapods 1024
fastlane 1024
playwright 2560
macports 256
firefox 1536
chrome 4096
zed 512
vscode 4096
clt 5120
uvmwork 8192
SIZES
tar -C "$work" -S -czf "$out" .
rm -r "$work"
ls -l "$out"
