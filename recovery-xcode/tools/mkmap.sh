#!/bin/bash
# mkmap.sh NAME [cache] [jobs] [files]: NAME/disk.map, a boot disk of recovery's files (run recovery.sh first), with
#   cache  full macOS's library cache in place of recovery's (CACHE_DIR: another folder with one, such as slimcache.py's)
#   jobs   recovery's launchd jobs for launchd on demand, without those in drop.txt (DEMAND=1: none starts by itself)
#   files  the host paths in added.txt, and our scripts of guest/
# mkmap.sh NAME xcode: a disk with Xcode (iOS and macOS SDKs), CoreSimulator, the device types and iOS 18.5's library cache
set -euo pipefail
T=$(cd "$(dirname "$0")" && pwd) name=$1; shift
line() { local IFS=$'\t'; printf '%s\n' "$*"; }
each() { # HOST_FOLDER GUEST_FOLDER SKIP_REGEX: the folder's entries but those that match
  local p
  for p in "$1"/*; do
    [[ ${p##*/} =~ ^($3)$ ]] && continue
    if [ -L "$p" ]; then line link "$2/${p##*/}" "$(readlink "$p")"
    elif [ -d "$p" ]; then line tree "$p" "$2/${p##*/}" all
    else line file "$p" "$2/${p##*/}"; fi
  done
}
xcode() {
  local x c p; x=$(readlink -f "${XCODE:-/Applications/Xcode.app}")
  line volume uvmxcode
  line file "$T/../uvm-layer.json" /uvm-layer.json 644
  each "$x/Contents" /Xcode.app/Contents 'Applications|Developer'
  each "$x/Contents/Developer" /Xcode.app/Contents/Developer 'Documentation|Platforms'
  for p in iPhoneOS iPhoneSimulator MacOSX; do line tree "$x/Contents/Developer/Platforms/$p.platform" "/Xcode.app/Contents/Developer/Platforms/$p.platform" all; done
  line tree /Library/Developer/PrivateFrameworks /add/Developer/PrivateFrameworks all
  line tree /Library/Developer/CoreSimulator/Profiles/DeviceTypes /add/Developer/CoreSimulator/Profiles/DeviceTypes all
  c=/Library/Developer/CoreSimulator/Caches/dyld/$(sw_vers -buildVersion)
  for p in "$c"/*iOS-18-5.22F77; do line tree "$p" "/caches/dyld/${c##*/}/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77" all; done
  for p in /Library/Apple/System/Library/Receipts/com.apple.pkg.{MobileDevice,CoreTypes,XcodeSystemResources}*; do line file "$p" "/add/Receipts/${p##*/}"; done
  for p in /var/db/receipts/com.apple.pkg.*; do [[ $p =~ MobileDevice|CoreTypes|Xcode ]] && line file "$p" "/add/receipts-db/${p##*/}"; done
  line file /Library/Preferences/com.apple.dt.Xcode.plist /add/com.apple.dt.Xcode.plist 644
}
extra() {
  local what p d
  line link /uvm Volumes/uvmdev
  for what in "$@"; do case $what in
    cache)
      d=${CACHE_DIR:-/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld}; [ -d "$d" ] || [ -n "${CACHE_DIR:-}" ] || d=/System/Library/dyld
      line drop /System/Library/dyld; line cache "$d" /System/Library/dyld
      line drop /System/Library/dyld/aot_shared_cache; line file /usr/lib/dyld /usr/lib/dyld ;;
    jobs)
      sudo env DISABLE="WindowServer /System/Installation/ LCA\.app Recovery\.app RecoveryOS.Agent loginwindow Setup.Assistant Installer.Progress Language.Chooser recoveryosd $(tr '\n' ' ' < "$T/drop.txt")" \
        KEEP="${KEEP:-}" JOB="${JOB:-agent}" "$VMM/recovery/jobs.sh" "$PWD/mnt" "$name.jobs"
      [ -z "${DEMAND:-}" ] || sudo python3 "$T/demand.py" "$name.jobs/root" >&2 ;;
    files)
      while IFS= read -r p; do
        # /Library is in memory in the VM, so what macOS keeps in /Library/Apple goes to /System/Library (setup.sh links it)
        [ -e "$p" ] || { echo "not on this Mac: $p" >&2; continue; }
        d=${p#/Library/Apple}
        if [ -d "$p" ]; then line tree "$p" "$d" all; else line file "$p" "$d"; fi
      done < "$T/../added.txt"
      grep '^/Library/Apple/' "$T/../added.txt" > "$name.links"; line file "$PWD/$name.links" /usr/local/uvm/xcode-links 644
      line link /Applications/Xcode.app /uvm/Xcode.app
      for p in "$T"/../guest/*; do line file "$p" "/usr/local/uvm/${p##*/}" 755; done ;;
    *) echo "mkmap.sh: $what?" >&2; exit 64 ;;
  esac; done
}
t0=$SECONDS
rm -rf "$name.new"; mkdir -p "$name.new"
if [ "${1:-}" = xcode ]; then xcode > "$name.new/spec"
else
  extra "$@" > "$name.new/extra"
  ROOT=$PWD/mnt EXTRA=$PWD/$name.new/extra "$VMM/hostbase/base-spec.sh" recovery > "$name.new/spec"
fi
sudo env CACHE_HASHES="${CACHE_HASHES:-all}" "$VMM/hostbase/build/hostfs" map "$name.new/spec" "$name.new/disk.map" > "$name.new/disk.json"
sudo chown "$(id -u)" "$name.new/disk.map"
sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' "$name.new/disk.json" > "$name.new/boot-uuid"
ln boot.kc "$name.new/boot.kc" 2> /dev/null || cp boot.kc "$name.new/boot.kc"
rm -rf "$name"; mv "$name.new" "$name"
echo "$name in $((SECONDS - t0)) s: $(cat "$name/disk.json")"
