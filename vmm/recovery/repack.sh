#!/bin/bash
# Make a new, larger raw disk image with the same system as Apple's recovery image, because
# diskutil can't grow that one's APFS container. Usage: repack.sh SRC.cdr OUT.cdr SIZE_MB. Needs sudo.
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
sudo mount -t apfs -o rdonly,nobrowse "/dev/$ssys" "$from/sys"; sudo mount -t apfs -o rdonly,nobrowse "/dev/$spre" "$from/pre"
rm -f "$out"; truncate -s "${size}m" "$out"; od=$(attach "$out")
{ diskutil partitionDisk "$od" GPT APFS uvm-first R
  first=$(vol "$od" sys) cont=$(vol "$od" sys | sed -E 's/s[0-9]+$//')
  diskutil apfs addVolume "$cont" APFS "$name" -role S -nomount
  diskutil apfs addVolume "$cont" APFS Preboot -role B -nomount
  diskutil apfs deleteVolume "$first"; } > /tmp/uvm-pack.txt 2>&1 || { cat /tmp/uvm-pack.txt; exit 1; }
osys=$(vol "$od" sys) opre=$(vol "$od" Preboot)
sudo mount -t apfs -o nobrowse "/dev/$osys" "$to/sys"; sudo mount -t apfs -o nobrowse "/dev/$opre" "$to/pre"
lap "volumes made ($osys, $opre)"
( cd "$from/sys"
  sudo mkdir -p "$to/sys/System/Library" "$to/sys/usr"; sudo chmod 755 "$to/sys" "$to/sys/System" "$to/sys/System/Library" "$to/sys/usr"
  { sudo find . -mindepth 1 -maxdepth 1 ! -type l ! -name System ! -name usr -print0
    sudo find System usr -mindepth 1 -maxdepth 1 ! -type l ! -path System/Library -print0
    sudo find System/Library -mindepth 1 -maxdepth 1 ! -type l ! -name PrivateFrameworks ! -name Frameworks -print0; } |
    sudo xargs -0 -P 6 -I{} ditto {} "$to/sys/{}"
  sudo find . System usr System/Library -mindepth 1 -maxdepth 1 -type l -exec cp -RP {} "$to/sys/{}" \;
  for d in PrivateFrameworks Frameworks; do
    sudo mkdir -p "$to/sys/System/Library/$d"; sudo chmod 755 "$to/sys/System/Library/$d"
    sudo find "System/Library/$d" -mindepth 1 -maxdepth 1 -print0 | sudo xargs -0 -P 6 -I{} ditto {} "$to/sys/{}"
  done )
lap "system copied: $(sudo find -x "$from/sys" | wc -l) files, now $(sudo find -x "$to/sys" ! -path '*/.fseventsd*' | wc -l)"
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
