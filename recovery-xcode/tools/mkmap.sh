#!/bin/bash
# mkmap.sh NAME [cache] [jobs] [files]: NAME/disk.map, a boot disk of recovery's files (run recovery.sh first), with
#   cache  full macOS's library cache in place of recovery's (CACHE_DIR: another folder with one, such as slimcache.py's)
#   jobs   recovery's launchd jobs for launchd on demand, without those in drop.txt (DEMAND=1: none starts by itself)
#   files  the host paths in added.txt, and our scripts of guest/ (added: without the scripts)
# mkmap.sh NAME xcode: a disk with Xcode (iOS and macOS SDKs), CoreSimulator, the device types and iOS 18.5's library cache
set -euo pipefail
. "$(dirname "$0")/spec.sh"
name=$1 t0=$SECONDS; shift
rm -rf "$name.new"; mkdir -p "$name.new"
if [ "${1:-}" = xcode ]; then { line volume uvmxcode; xcode_files; support_files; ios_cache; } > "$name.new/spec"
else
  export ROOT=$PWD/mnt
  base_extra "$PWD/$name" "$@" > "$name.new/extra"
  EXTRA=$PWD/$name.new/extra "$VMM/hostbase/base-spec.sh" recovery > "$name.new/spec"
fi
finish_map "$name"
echo "$name in $((SECONDS - t0)) s: $(cat "$name/disk.json")"
