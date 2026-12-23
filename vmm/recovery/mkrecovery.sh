#!/bin/bash
# Build a bootable uvm image from Apple's recoveryOS (BaseSystem), with our own
# init (init.sh) started by launchd in place of the Recovery app.
# Usage: mkrecovery.sh SRC_IMAGE OUT.cdr FACTS.txt [PAYLOAD_DIR]
# PAYLOAD_DIR is copied to /usr/local/uvm in the image. Needs sudo.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$1 out=$2 facts=$3 payload=${4:-}
SIZE=${SIZE:-8g}
DISABLE=${DISABLE:-"WindowServer /System/Installation/ LCA\.app Recovery\.app loginwindow Setup.Assistant"}
s=/tmp/uvm-rsrc d=/nonexistent
t0=$SECONDS
lap() { echo "mkrecovery: $1 at $((SECONDS - t0)) s"; }
disk=""
cleanup() { hdiutil detach -force "$s" >/dev/null 2>&1 || true; [ -n "$disk" ] && hdiutil detach -force "$disk" >/dev/null 2>&1 || true; }
trap cleanup EXIT
mkdir -p "$s"
key=(); case $src in *.cdr) key=(-imagekey diskimage-class=CRawDiskImage);; esac
hdiutil attach -nobrowse -readonly -noverify -owners on "${key[@]}" -mountpoint "$s" "$src" >/dev/null
(
  set +e +o pipefail
  echo "== source volume"; diskutil info "$s" | grep -E "File System|Sealed|Volume Name|Role|Snapshot|Read-Only|Container Total|Volume Used"
  echo "== size"; sudo du -sh "$s" 2>/dev/null
  echo "== top level"; ls -la "$s"
  echo "== largest folders"; sudo du -xm -d 3 "$s" 2>/dev/null | sort -rn | head -40
  echo "== kernel collections"; ls -la "$s/System/Library/KernelCollections"
  echo "== dyld"; ls -la "$s/System/Library/dyld" "$s/System/Volumes/Preboot/Cryptexes" 2>&1 | head
  echo "== libraries in the dyld cache (selected)"
  sudo cat "$s"/System/Library/dyld/dyld_shared_cache_x86_64* 2>/dev/null | grep -a -o -E \
    "/usr/lib/(libicucore|libz|libxml2|libsqlite3|libcurl|libc\+\+)[A-Za-z0-9._]*dylib|/System/Library/Frameworks/(CoreFoundation|Security|Network|SystemConfiguration|CoreServices|Foundation|GSS|Kerberos)\.framework" \
    | sort | uniq -c | head -40
  echo "== tools"; for t in bash zsh perl python3 ruby curl tar git xcodebuild clang make ssh rsync; do
    p=""; for dir in bin usr/bin sbin usr/sbin usr/local/bin; do [ -e "$s/$dir/$t" ] && p=/$dir/$t; done; echo "$t: ${p:-missing}"; done
  echo "== boot plist"; cat "$s/Library/Preferences/SystemConfiguration/com.apple.Boot.plist" 2>/dev/null
) > "$facts" 2>&1
lap "source inspected"
rm -f "$out"; mkfile -n "$SIZE" "$out"
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$out" | awk 'NR==1 {print $1}')
diskutil eraseDisk APFS "uvm recovery" GPT "$disk" >/dev/null
d="/Volumes/uvm recovery"
sudo diskutil enableOwnership "$d" >/dev/null
lap "empty volume ready"
sudo ditto "$s" "$d"
lap "recovery copied"
args=(); for p in $DISABLE; do args+=(--disable "$p"); done
sudo python3 "$here/launchd-edit.py" "$d" /tmp/uvm-jobs.txt "${args[@]}" --add com.github.uvm.init=/usr/local/uvm/init.sh
{ echo "== launchd jobs"; cat /tmp/uvm-jobs.txt; } >> "$facts"
sudo mkdir -p "$d/usr/local/uvm"
[ -n "$payload" ] && sudo ditto "$payload" "$d/usr/local/uvm"
sudo install -m 755 "$here/init.sh" "$d/usr/local/uvm/init.sh"
sudo chown -R root:wheel "$d/usr/local/uvm" "$d/Library/LaunchDaemons"
sudo bless --folder "$d/System/Library/CoreServices" --label "uvm recovery" 2>&1 | tail -2 || true
{ echo "== image volume"; diskutil info "$d" | grep -E "File System|Volume Name|Volume Used|Container Total"; } >> "$facts"
lap "image prepared"
hdiutil detach "$disk" >/dev/null
lap "image written"
