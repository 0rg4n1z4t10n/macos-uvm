#!/bin/bash
# Make a new, larger raw disk image with the same system as Apple's recovery image, because
# diskutil can't grow that one's APFS container. Files are copied as they are (compressed
# ones stay so), except those in UNCOMPRESS="PATH...", which are stored unpacked.
# Usage: [UNCOMPRESS=...] repack.sh SRC.cdr OUT.cdr SIZE_MB. Needs sudo.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$1 out=$2 size=$3
from=/tmp/uvm-pack-from to=/tmp/uvm-pack-to
sd="" od=""
t0=$SECONDS; lap() { echo "repack: $1 at $((SECONDS - t0)) s"; }
attach() { hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$@" | awk 'NR==1 {print $1}'; }
cleanup() {
  for m in "$from/sys" "$from/pre" "$to/sys" "$to/pre"; do sudo umount "$m" 2>/dev/null || true; done
  for d in $sd $od; do hdiutil detach -force "$d" > /dev/null 2>&1 || true; done
}
trap cleanup EXIT
vol() { python3 "$here/volumes.py" "$1" | awk -F'\t' -v n="$2" '(n == "Preboot") == ($2 == "Preboot") && $2 != "Recovery" && $2 != "VM" && $2 != "Update" {print $1; exit}'; }
uuid() { diskutil info -plist "$1" | plutil -extract VolumeUUID raw -; }
sudo mkdir -p "$from/sys" "$from/pre" "$to/sys" "$to/pre"
sd=$(attach -readonly "$src"); ssys=$(vol "$sd" sys) spre=$(vol "$sd" Preboot)
name=$(diskutil info -plist "$ssys" | plutil -extract VolumeName raw -)
sudo mount -t apfs -o rdonly "/dev/$ssys" "$from/sys"; sudo mount -t apfs -o rdonly "/dev/$spre" "$from/pre"
rm -f "$out"; truncate -s "${size}m" "$out"; od=$(attach "$out")
diskutil partitionDisk "$od" GPT APFS "$name" R > /tmp/uvm-pack.txt 2>&1 || { cat /tmp/uvm-pack.txt; exit 1; }
osys=$(vol "$od" sys); cont=${osys%s*}
diskutil apfs addVolume "$cont" APFS Preboot -role B -nomount >> /tmp/uvm-pack.txt 2>&1 || { cat /tmp/uvm-pack.txt; exit 1; }
opre=$(vol "$od" Preboot)
diskutil unmount "$osys" > /dev/null 2>&1 || true
diskutil apfs changeVolumeRole "$osys" S >> /tmp/uvm-pack.txt 2>&1 || tail -2 /tmp/uvm-pack.txt
sudo mount -t apfs "/dev/$osys" "$to/sys"; sudo mount -t apfs "/dev/$opre" "$to/pre"
lap "volumes made ($osys, $opre)"
sudo ditto "$from/sys" "$to/sys"
lap "system copied"
for p in ${UNCOMPRESS:-}; do
  sudo rm -rf "${to:?}/sys/$p"; sudo ditto --nohfsCompression "$from/sys/$p" "$to/sys/$p"
done
[ -n "${UNCOMPRESS:-}" ] && lap "unpacked $UNCOMPRESS"
su=$(uuid "$ssys") ou=$(uuid "$osys"); echo "volume $su is now $ou"
for d in "$from/pre"/*; do
  n=$(basename "$d"); case $n in .*) continue ;; esac
  [ "$n" = "$su" ] && n=$ou
  sudo ditto "$d" "$to/pre/$n"
done
sudo ls "$to/pre" "$to/pre/$ou"
cs=$to/pre/$ou/System/Library/CoreServices
sudo bless --folder "$cs" --bootefi "$cs/boot.efi" 2>&1 | tail -2 || true
df -m "$to/sys" | tail -1
lap "Preboot copied"
