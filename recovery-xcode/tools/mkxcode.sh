#!/bin/bash
# mkxcode.sh OUT.dmg [SIZE] [RUNTIME_BUILD]: a disk with this Mac's own Xcode
# (iOS and macOS SDKs only) and the ready-made shared cache of one iOS runtime.
set -euo pipefail
out=$1 size=${2:-14g} runtime=${3:-22F77}
xcode=$(readlink -f "${XCODE:-/Applications/Xcode.app}")
t0=$SECONDS; lap() { echo "mkxcode: $1 at $((SECONDS - t0)) s"; }
rm -f "$out"; hdiutil create -quiet -size "$size" -fs APFS -volname uvmxcode -layout GPTSPUD -type UDIF "$out"
d=/tmp/uvm-xcode; mkdir -p "$d"
disk=$(hdiutil attach -nobrowse -noverify -owners on -mountpoint "$d" "$out" | awk 'NR==1 {print $1}')
sudo mdutil -i off "$d" > /dev/null 2>&1 || true
lap "disk made"
copy() { # path below the app; ditto keeps files compressed as they are
  sudo mkdir -p "$d/Xcode.app/$(dirname "$1")"; sudo ditto "$xcode/$1" "$d/Xcode.app/$1"
}
for p in "$xcode"/Contents/*; do
  case ${p##*/} in Applications|Developer) ;; *) copy "Contents/${p##*/}" ;; esac
done
for p in "$xcode"/Contents/Developer/*; do
  case ${p##*/} in Documentation|Platforms) ;; *) copy "Contents/Developer/${p##*/}" ;; esac
done
lap "Xcode without platforms copied ($(df -m "$d" | awk 'NR==2 {print $3}') MB)"
for p in iPhoneOS iPhoneSimulator MacOSX; do copy "Contents/Developer/Platforms/$p.platform"; done
lap "Xcode copied ($(df -m "$d" | awk 'NR==2 {print $3}') MB)"
c=$(ls -d /Library/Developer/CoreSimulator/Caches/dyld/*/*."$runtime" | head -1)
sudo mkdir -p "$d/Caches/${c#*/Caches/}"; sudo ditto "$c" "$d/Caches/${c#*/Caches/}"
lap "simulator cache copied ($(df -m "$d" | awk 'NR==2 {print $3}') MB)"
hdiutil detach "$disk" > /dev/null || hdiutil detach -force "$disk" > /dev/null
