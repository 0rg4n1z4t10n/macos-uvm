#!/bin/bash
# mkroot.sh BASESYSTEM.cdr OUT.raw: a writable copy of this Mac's recoveryOS
# that starts guest/init.sh instead of the Recovery app.
# ADD=FILE       copy the host paths listed in FILE into it
# CACHE=host     replace its shared cache with the host's full one (and dyld)
# KEEP=REGEX     launchd jobs that stay although DISABLE matches them
# DISABLE="A B"  launchd jobs to leave out
# JOBS=DIR       extra launchd plists, added to launchd's job cache
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$1 out=$2 SIZE=${SIZE:-16g}
DISABLE=${DISABLE-"WindowServer /System/Installation/ LCA\.app Recovery\.app loginwindow Setup.Assistant"}
d=/tmp/uvm-root
t0=$SECONDS; lap() { echo "mkroot: $1 at $((SECONDS - t0)) s"; }
disk=""
trap 'sudo umount "$d" 2>/dev/null; [ -n "$disk" ] && hdiutil detach -force "$disk" > /dev/null 2>&1 || true' EXIT
rm -f "$out"; cp -c "$src" "$out" 2>/dev/null || cp "$src" "$out"; chmod u+w "$out"
truncate -s "$SIZE" "$out" 2>/dev/null || python3 - "$out" "$SIZE" <<'P'
import os, sys
os.truncate(sys.argv[1], int(sys.argv[2][:-1]) << 30)
P
python3 "$here/growgpt.py" "$out"
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$out" | awk 'NR==1 {print $1}')
phys=$(diskutil list "$disk" | awk '/Apple_APFS/ {print $NF; exit}')
diskutil apfs resizeContainer "$phys" 0 | tail -1
cont=$(diskutil info "$phys" | awk '/APFS Container:/ {print $NF}')
vol=$(diskutil list "$cont" | awk '/Base System/ {print $NF; exit}')
mkdir -p "$d"; sudo mount -t apfs -o nobrowse,owners "/dev/$vol" "$d"
lap "root mounted ($vol)"

sudo mkdir -p "$d/uvm" "$d/usr/local/uvm"
sudo install -o root -g wheel -m 755 "$here/../guest/init.sh" "$d/usr/local/uvm/init.sh"
sudo install -o root -g wheel -m 755 "$AGENT" "$d/usr/local/uvm/uvm-agent"
t=$d/System/Library/Templates/Data
sudo mkdir -p "$t/Library/Preferences" "$t/private/var/root/Library" "$t/private/var/db"
sudo rm -rf "$t/Library/Developer"; sudo ln -s /uvm/Library/Developer "$t/Library/Developer"
sudo rm -rf "$t/private/var/root/Library/Developer"; sudo ln -s /uvm/root/Library/Developer "$t/private/var/root/Library/Developer"
sudo ln -sfn /uvm/Xcode.app/Contents/Developer "$t/private/var/db/xcode_select_link"
sudo ln -sfn /uvm/Xcode.app "$d/Applications/Xcode.app"
[ -f /Library/Preferences/com.apple.dt.Xcode.plist ] && sudo cp /Library/Preferences/com.apple.dt.Xcode.plist "$t/Library/Preferences/"

if [ "${CACHE:-}" = host ]; then
  h=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; [ -d "$h" ] || h=/System/Library/dyld
  sudo rm -f "$d"/System/Library/dyld/dyld_shared_cache_*
  for f in "$h"/dyld_shared_cache_x86_64*; do
    case $f in *.map|*.atlas|*.symbols) ;; *) sudo ditto "$f" "$d/System/Library/dyld/$(basename "$f")" ;; esac
  done
  sudo cp -p /usr/lib/dyld "$d/usr/lib/dyld"
  du -sh "$d/System/Library/dyld"; lap "host shared cache copied"
fi
if [ -n "${ADD:-}" ]; then
  while IFS= read -r p; do
    [ -e "$p" ] || { echo "not on the host: $p"; continue; }
    sudo mkdir -p "$d$(dirname "$p")"
    sudo rsync -aE --ignore-existing "$p" "$d$(dirname "$p")/" 2>&1 | grep -v "^$" | head -3 || true
  done < "$ADD"
  lap "host paths added"
fi

args=(); for p in $DISABLE; do args+=(--disable "$p"); done
sudo python3 "$here/launchjobs.py" "$d" "${args[@]}" ${KEEP:+--keep "$KEEP"} ${JOBS:+--jobs "$JOBS"} --add dev.uvm.init=/usr/local/uvm/init.sh > "$out.jobs.txt"
head -3 "$out.jobs.txt"
df -h "$d" | tail -1
sudo umount "$d"; hdiutil detach "$disk" > /dev/null; disk=""
lap "image written"
