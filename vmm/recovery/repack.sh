#!/bin/bash
# Make a new, larger raw disk image with the same system as Apple's recovery image, because
# diskutil can't grow that one's APFS container. Usage: repack.sh SRC.cdr OUT.cdr SIZE_MB. Needs sudo.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/mount.sh"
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
rm -f "$out" "$out.src"; cp -c "$src" "$out.src" 2>/dev/null || cp "$src" "$out.src"
sd=$(attach "$out.src"); ssys=$(vol "$sd" sys) spre=$(vol "$sd" Preboot)
truncate -s "${size}m" "$out"; od=$(attach "$out")
diskutil partitionDisk "$od" GPT APFS uvm-first R > /tmp/uvm-pack.txt 2>&1 || { cat /tmp/uvm-pack.txt; exit 1; }
osys=$(vol "$od" sys)
sudo asr restore --source "/dev/$ssys" --target "/dev/$osys" --erase --noprompt --noverify > /tmp/uvm-pack.txt 2>&1 || { tr '\r' '\n' < /tmp/uvm-pack.txt | tail -8; exit 1; }
lap "system copied"
osys=$(vol "$od" sys) opre=$(vol "$od" Preboot)
[ -n "$opre" ] || { diskutil apfs addVolume "${osys%s*}" APFS Preboot -role B -nomount > /tmp/uvm-pack.txt 2>&1 || { cat /tmp/uvm-pack.txt; exit 1; }; opre=$(vol "$od" Preboot); }
diskutil apfs list "${osys%s*}" | grep -E "Volume disk|Role|Name:|Sealed|Mount"
for v in "$osys" "$opre" "$ssys" "$spre"; do sudo diskutil unmount force "$v" > /dev/null 2>&1 || true; done
mount_volume rdonly,nobrowse "$ssys" "$from/sys"; mount_volume rdonly,nobrowse "$spre" "$from/pre"
mount_volume nobrowse "$osys" "$to/sys"
# asr leaves a snapshot of what it wrote, which would keep the blocks of every file replaced later.
for u in $(diskutil apfs listSnapshots -plist "$osys" | grep -A1 SnapshotUUID | sed -n 's|.*<string>\(.*\)</string>.*|\1|p'); do
  sudo diskutil apfs deleteSnapshot "$osys" -uuid "$u" | tail -1
done
mount_volume nobrowse "$opre" "$to/pre"
su=$(uuid "$ssys") ou=$(uuid "$osys"); echo "volume $su is now $ou"
[ -d "$from/pre/$su" ] || { echo "repack.sh: Preboot of the source has no folder for its system $su" >&2; exit 1; }
for d in "$from/pre"/*; do
  n=$(basename "$d"); case $n in .*) continue ;; esac
  [ "$n" = "$su" ] && n=$ou
  sudo ditto "$d" "$to/pre/$n"
done
sudo ls -a "$to/pre" "$to/pre/$ou"
cs=$to/pre/$ou/System/Library/CoreServices
sudo bless --folder "$cs" --bootefi "$cs/boot.efi" 2>&1 | tail -2 || true
df -m "$to/sys" | tail -1
lap "Preboot copied"; rm -f "$out.src"
