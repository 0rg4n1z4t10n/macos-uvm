#!/bin/bash
# The base disk of one macOS build, from Apple's own files: disk.img, boot.kc and boot-uuid in DIR.
#   base.sh SOURCE_JSON DIR
# SOURCE_JSON: {"kind": "recovery", "board": ..., "mlb": ..., "os": "default"|"latest"}   Apple's recovery service
#              {"kind": "installer", "url": ...}   the recovery system inside InstallAssistant.pkg
#              {"kind": "update", "url": ...}      the same in a whole update that Apple serves by itself; only that part is read
#              {"kind": "ipsw", "url": ..., "libraries": 1}   the system volume of a restore image for Apple silicon,
#              which holds the Intel system too, small set of files; the library cache from another of its images (13 on)
# Env: VMM, a checkout with vmm/; MIN, the oldest macOS our programs are built for (11.0). Needs macOS and sudo. Downloads go away with the work folder.
set -euo pipefail
[ $# -eq 2 ] || { sed -n '2,/^set /s/^# \{0,1\}//p' "$0" | grep -v '^set '; exit 64; }
here=$(cd "$(dirname "$0")" && pwd)
field() { python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get(sys.argv[2], ""))' "$source" "$1"; }
source=$1; mkdir -p "$2"; out=$(cd "$2" && pwd)
[ -z "${MIN:-}" ] || rm -rf "$VMM/vmm/guest/build"
make -s -C "$VMM/vmm/guest" MIN="${MIN:-11.0}" > /dev/null; make -s -C "$VMM/vmm/hostbase"
[ "$(field kind)" != recovery ] || make -s -C "$VMM/vmm/guest" old > /dev/null
work=$(mktemp -d "$out/work.XXXX"); mounted=() unmount=()
cleanup() { for m in ${unmount[@]+"${unmount[@]}"}; do sudo umount "$m" 2> /dev/null || true; done; for m in ${mounted[@]+"${mounted[@]}"}; do sudo hdiutil detach -quiet "$m" 2> /dev/null || sudo hdiutil detach -quiet -force "$m" || true; done; sudo rm -rf "$work"; }
trap cleanup EXIT
mount_image() { # IMAGE NAME: read-only, not in the Finder
  mkdir -p "$work/$2"; sudo hdiutil attach -quiet -nobrowse -readonly -noverify -mountpoint "$work/$2" "$1"; mounted=("$work/$2" ${mounted[@]+"${mounted[@]}"})
}
files=recovery
case $(field kind) in
  recovery)
    python3 "$here/../ci/fetch.py" --board "$(field board)" --mlb "$(field mlb)" --os "$(field os)" - "$work"
    image=$work/recovery.dmg ;;
  installer)
    python3 "$here/../ci/pkgcheck.py" "$(field url)" save SharedSupport.dmg "$work/SharedSupport.dmg"
    mount_image "$work/SharedSupport.dmg" support
    zip=$(find "$work/support" -name '*.zip' -path '*MacSoftwareUpdate*' | head -1)
    python3 "$here/../ci/base-from-zip.py" "$zip" "$work/BaseSystem.dmg"
    sudo hdiutil detach -quiet "$work/support" && mounted=() && rm "$work/SharedSupport.dmg"
    image=$work/BaseSystem.dmg ;;
  update)
    python3 "$here/../ci/base-from-zip.py" "$(field url)" "$work/BaseSystem.dmg"
    image=$work/BaseSystem.dmg ;;
  ipsw)
    python3 "$here/../ci/ipsw_part.py" "$(field url)" "$work/system.dmg" > /dev/null
    image=$work/system.dmg files=small
    if [ "$(field libraries)" ]; then
      python3 "$here/../ci/ipsw_part.py" "$(field url)" "$work/libraries.dmg" "$(field libraries)" > /dev/null
      mount_image "$work/libraries.dmg" libraries
      printf 'cache\t%s\t%s\n' "$work/libraries/System/Library/dyld" /System/Library/dyld > "$work/extra"
      export EXTRA=$work/extra
    fi ;;
  *) echo "unknown source: $source" >&2; exit 64 ;;
esac
# Apple's recovery system is an HFS+ disk, or an APFS one with its kernel on a volume of its own.
sudo hdiutil attach -nobrowse -readonly -noverify -nomount -plist "$image" > "$work/attached"
dev=$(python3 -c 'import plistlib,sys; print(min((e["dev-entry"] for e in plistlib.load(open(sys.argv[1], "rb"))["system-entities"]), key=lambda d: (len(d), d)))' "$work/attached")
mounted=("$dev" ${mounted[@]+"${mounted[@]}"})
root=$work/system pre=$work/preboot; mkdir -p "$root" "$pre"
vols=$(python3 "$VMM/vmm/recovery/volumes.py" "$dev"); echo "$dev: ${vols:-no APFS volumes}"
if [ -n "$vols" ]; then
  sudo mount -t apfs -o rdonly,nobrowse "/dev/$(echo "$vols" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')" "$root"; unmount=("$root")
  p=$(echo "$vols" | awk -F'\t' '$2 == "Preboot" {print $1}')
  [ -z "$p" ] || { sudo mount -t apfs -o rdonly,nobrowse "/dev/$p" "$pre"; unmount+=("$pre"); }
else
  hfs=$(python3 -c 'import plistlib,sys; print(next(e["dev-entry"] for e in plistlib.load(open(sys.argv[1], "rb"))["system-entities"] if "HFS" in e.get("content-hint", "")))' "$work/attached")
  sudo mount -t hfs -o rdonly,nobrowse "$hfs" "$root"; unmount=("$root")
fi
[ -d "$root/System/Library" ] || { echo "no macOS system in $image:" >&2; ls "$root" >&2; exit 1; }
kc=$(sudo find "$root/System/Library/KernelCollections" "$pre" -name BootKernelExtensions.kc 2> /dev/null | head -1 || true)
[ -n "$kc" ] || kc=$(sudo python3 "$here/../ci/find-kernel.py" "$root")
echo "kernel: ${kc#"$work"}"
sudo cp "$kc" "$work/kernel" && sudo chown "$(id -u)" "$work/kernel" && kc=$work/kernel
sudo env ROOT="$root" KERNEL="$kc" EXTRA="${EXTRA:-}" "$VMM/vmm/hostbase/hostbase.sh" image "$out/hfs" "$files"
sudo chown -R "$(id -u)" "$out/hfs"
mv "$out"/hfs/{disk.img,boot.kc,image.json} "$out/"; rm -rf "$out/hfs"
sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' "$out/image.json" | head -1 > "$out/boot-uuid.new"
echo "$out: $(tail -1 "$out/image.json" | cut -c1-200)"
[ -s "$out/boot-uuid.new" ] && mv "$out/boot-uuid.new" "$out/boot-uuid"
