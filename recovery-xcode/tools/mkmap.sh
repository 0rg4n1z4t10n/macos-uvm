#!/bin/bash
# mkmap.sh NAME [cache] [jobs] [files]: NAME/disk.map, a boot disk of recovery's files (run recovery.sh first), with
#   cache  full macOS's library cache in place of recovery's (CACHE_DIR: another folder with one, such as slimcache.py's)
#   jobs   recovery's launchd jobs for launchd on demand, without those in drop.txt (DEMAND=1: none starts by itself)
#   files  the host paths in added.txt, and our scripts of guest/ (added: without the scripts)
# mkmap.sh NAME xcode: a disk with Xcode (iOS and macOS SDKs), CoreSimulator, the device types and iOS 18.5's library cache
# mkmap.sh NAME runtime: a disk with the iOS runtime's files
# mkmap.sh NAME syslib PART...: a layer that stands in for /System/Library, recovery's with those parts' changes; the
#   boot disk made with REST=1 and the same parts has the others
set -euo pipefail
. "$(dirname "$0")/spec.sh"
name=$1 t0=$SECONDS; shift
rm -rf "$name.new"; mkdir -p "$name.new"
if [ "${1:-}" = xcode ]; then { line volume uvmxcode; xcode_files; support_files; ios_cache; } > "$name.new/spec"
elif [ "${1:-}" = runtime ]; then { line volume ios; runtime_files; } > "$name.new/spec"
elif [ "${1:-}" = syslib ]; then
  shift; export ROOT=$PWD/mnt
  { line volume uvmsyslib; line tree "$ROOT/System/Library" / all; line file "$T/../uvm-syslib.json" /uvm-layer.json 644
    base_extra "$PWD/$name" "$@" | split_syslib; } > "$name.new/spec"
else
  export ROOT=$PWD/mnt
  base_extra "$PWD/$name" "$@" | if [ -n "${REST:-}" ]; then split_syslib rest; else cat; fi > "$name.new/extra"
  EXTRA=$PWD/$name.new/extra WORK=$PWD/$name.base "$VMM/hostbase/base-spec.sh" recovery > "$name.new/spec"
fi
finish_map "$name"
echo "$name in $((SECONDS - t0)) s: $(cat "$name/disk.json")"
