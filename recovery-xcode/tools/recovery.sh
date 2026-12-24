#!/bin/bash
# recovery.sh: in $OUT, mount this Mac's recovery system read-only on mnt/ and take its kernel collection (boot.kc).
# The mount stays: maps refer to its files.
set -euo pipefail
[ -d mnt/System ] && [ -f boot.kc ] && exit
"$VMM/ci/get-basesystem.sh"
dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
vols=$(python3 "$VMM/recovery/volumes.py" "$dev")
mkdir -p mnt pre
sudo mount -t apfs -o rdonly,nobrowse "/dev/$(awk -F'\t' '$2 == "Preboot" {print $1}' <<< "$vols")" "$PWD/pre"
kc=$(sudo find pre -path "*/boot/System/Library/KernelCollections/BootKernelExtensions.kc" | head -1)
sudo cp "$kc" boot.kc; sudo chown "$(id -u)" boot.kc; chmod u+w boot.kc; sudo umount "$PWD/pre"
sudo mount -t apfs -o rdonly,nobrowse "/dev/$(awk -F'\t' '$2 != "Preboot" {print $1; exit}' <<< "$vols")" "$PWD/mnt"
grep -A1 ProductBuildVersion mnt/System/Library/CoreServices/SystemVersion.plist | tail -1
