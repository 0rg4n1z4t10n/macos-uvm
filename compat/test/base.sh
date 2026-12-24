#!/bin/bash
# The base disk of one macOS build, from Apple's own files: disk.img, boot.kc and boot-uuid in DIR.
#   base.sh SOURCE_JSON DIR
# SOURCE_JSON: {"kind": "recovery", "board": ..., "mlb": ..., "os": "default"|"latest"}   Apple's recovery service
#              {"kind": "installer", "url": ...}   the recovery system inside InstallAssistant.pkg
#              {"kind": "ipsw", "url": ..., "libraries": 1}   the system volume of a restore image for Apple silicon,
#              which holds the Intel system too, small set of files; the library cache from another of its images (13 on)
# Env: VMM, a checkout with vmm/. Needs macOS and sudo. Downloads go away with the work folder.
set -euo pipefail
[ $# -eq 2 ] || { sed -n '2,/^set /s/^# \{0,1\}//p' "$0" | grep -v '^set '; exit 64; }
here=$(cd "$(dirname "$0")" && pwd)
field() { python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get(sys.argv[2], ""))' "$source" "$1"; }
source=$1; mkdir -p "$2"; out=$(cd "$2" && pwd)
make -s -C "$VMM/vmm/guest" > /dev/null; make -s -C "$VMM/vmm/hostbase"
work=$(mktemp -d "$out/work.XXXX"); mounted=()
cleanup() { for m in ${mounted[@]+"${mounted[@]}"}; do hdiutil detach -quiet "$m" 2> /dev/null || hdiutil detach -quiet -force "$m" || true; done; rm -rf "$work"; }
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
    curl -fsS --retry 3 -o "$work/pkg" "$(field url)"
    (cd "$work" && xar -xf pkg SharedSupport.dmg); rm "$work/pkg"
    mount_image "$work/SharedSupport.dmg" support
    zip=$(find "$work/support" -name '*.zip' -path '*MacSoftwareUpdate*' | head -1)
    unzip -q -j "$zip" '*Restore/BaseSystem.dmg' -d "$work"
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
mount_image "$image" system
root=$work/system
[ -d "$root/System/Library" ] || { echo "no macOS system in $image:" >&2; ls "$root" >&2; exit 1; }
kc=$root/System/Library/KernelCollections/BootKernelExtensions.kc
[ -f "$kc" ] || { echo "no kernel collection: this version needs the loader for older kernels" >&2; exit 2; }
sudo env ROOT="$root" KERNEL="$kc" EXTRA="${EXTRA:-}" "$VMM/vmm/hostbase/hostbase.sh" image "$out/hfs" "$files"
sudo chown -R "$(id -u)" "$out/hfs"
mv "$out"/hfs/{disk.img,boot.kc,image.json} "$out/"; rm -rf "$out/hfs"
sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' "$out/image.json" | head -1 > "$out/boot-uuid.new"
[ -s "$out/boot-uuid.new" ] && mv "$out/boot-uuid.new" "$out/boot-uuid"
