#!/bin/bash
# checklayers.sh: on Linux, check the recipes of layers/ without a Mac: they parse by uvm's rules (layers/check.py), and host.sh and
# mklayer.sh make their disks from small stand-in trees, which are then read back. VMM: a vmm/ folder with hostbase/ and
# recovery/ (default: this checkout's). MANIFEST: uvm's Manifest.swift (default: this checkout's). Needs ruby, PyYAML and sudo or root.
set -euo pipefail
T=$(cd "$(dirname "$0")" && pwd) X=$(cd "$(dirname "$0")/.." && pwd)
export VMM=${VMM:-$X/../vmm}
python3 "$X/layers/check.py" manifests "${MANIFEST:-$X/../Sources/UVMCore/Manifest.swift}" "$X"/layers/*/uvm.yaml
[ -f "$VMM/hostbase/hostfs.c" ] || { echo "no hostbase/ in $VMM: set VMM" >&2; exit 2; }
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
export HOSTFS=$w/hostfs; (cd "$VMM/hostbase" && cc -O2 -std=gnu11 -pthread -o "$HOSTFS" hostfs.c $(ls hfsclean.c 2> /dev/null))
python3 "$X/layers/check.py" standin "$w" "$X"
export HOST_ROOT=$w/mac PATH=$w/bin:$PATH GUEST=$w/guest HOME=$w/home
mkdir -p "$w/out"; cd "$w/out"; ln -s "$w/recovery" mnt; echo kernel > boot.kc
try() { local log=$1; shift; "$@" > "$log.log" 2>&1 || { cat "$log.log"; exit 1; }; }
for l in compile build simulator; do try $l env COPY="uvmxcode uvmbuild uvmsim base ios" "$T/mklayer.sh" $l; done
try map env RUNTIME=map "$T/mklayer.sh" build; mv layers/build.vm layers/map.vm
try again "$T/mklayer.sh" build
if grep -E '^disks/.* in ' again.log; then echo "a disk was made again"; exit 1; fi
try all env DEMAND=1 "$T/mkmap.sh" all cache jobs files
try xcode "$T/mkmap.sh" xcode xcode
try syslib env DEMAND=1 "$T/mkmap.sh" syslib syslib cache jobs files; try rest env DEMAND=1 REST=1 "$T/mkmap.sh" rest cache jobs files
grep -q /System/Library rest/extra 2> /dev/null && { echo "the boot disk still changes /System/Library"; exit 1; }
for f in dyld LaunchDaemons xpc/launchd.plist uvm-syslib.json; do "$HOSTFS" list syslib/disk.map 2> /dev/null | grep -q "$f" || echo "syslib: no $f"; done
python3 "$X/layers/check.py" disks "$w" "$X" "$VMM"
