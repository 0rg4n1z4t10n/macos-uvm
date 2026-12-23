#!/bin/bash
# rewrite.sh DISK.raw FILE: write FILE anew, in one piece, on the disk's HFS+ volume.
# OpenCore's OpenHfsPlus driver can't read a file in more than eight pieces, and
# the kernel cache on the 10.7 recovery image is one.
set -euo pipefail
disk=$1 file=$2 m=$(mktemp -d)
dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "$disk" | awk '/Apple_HFS/ {print $1; exit}')
[ -n "$dev" ]
done=""
trap '[ -n "$done" ] || { sudo umount "$m" 2> /dev/null; hdiutil detach -force "${dev%s*}" > /dev/null; } || true' EXIT
sudo mount -t hfs "$dev" "$m"
df -k "$m" | tail -1; ls -l "$m/$file"
before=$(shasum -a 256 < "$m/$file")
sudo cp -p "$m/$file" "$m/$file.new"
[ "$(shasum -a 256 < "$m/$file.new")" = "$before" ]
sudo mv "$m/$file.new" "$m/$file"
sync; sudo umount "$m"
for _ in 1 2 3 4 5; do hdiutil detach "${dev%s*}" && break; sleep 3; done
done=1
