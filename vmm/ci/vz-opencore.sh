#!/bin/bash
# Experiment: can Virtualization.framework on an Intel Mac run OpenCore and
# boot x86_64 macOS (this runner's recoveryOS)? Run after qemu-recovery.sh
# (reuses BaseSystem.cdr). Tries each disk bus macOS might have a driver for.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-qemu}; cd "$OUT"
swiftc -O -o vzefi "$here/../vzefi/main.swift" -framework Virtualization -framework AppKit
codesign -f -s - --entitlements "$here/../vzefi/vz.entitlements" vzefi

python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz --log file >/dev/null
for bus in virtio nvme usb; do
  echo "== VZ EFI, recovery on $bus"
  rm -f oc-vz.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD \
    -format UDTO -srcfolder oc-vz oc-vz
  mkdir -p "shots-vz-$bus"; rm -f vars-vz.bin
  ./vzefi --vars vars-vz.bin --disk oc-vz.cdr,virtio --disk "BaseSystem.cdr,ro,$bus" \
    --console "console-vz-$bus.log" --seconds "${SECS:-120}" --shots "shots-vz-$bus" \
    2>&1 | tee "vz-$bus.log"
  # OpenCore's own log lands on the ESP.
  if dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage oc-vz.cdr | awk '/Windows_FAT|Microsoft|EFI/ {print $1}' | tail -1); then
    mp=$(mktemp -d); mount -t msdos "$dev" "$mp" 2>/dev/null && cp "$mp"/opencore-*.txt . 2>/dev/null && \
      for f in opencore-*.txt; do mv "$f" "oc-vz-$bus-$f"; done
    umount "$mp" 2>/dev/null; hdiutil detach -quiet "${dev%s*}" || true
  fi
  ls "oc-vz-$bus-"* 2>/dev/null && tail -15 "oc-vz-$bus-"opencore-*.txt
  wc -c "console-vz-$bus.log"; ls "shots-vz-$bus" | tail -3
done
