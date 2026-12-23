#!/bin/bash
# Experiment: can Virtualization.framework on an Intel Mac run OpenCore and
# boot x86_64 macOS (this runner's recoveryOS)? Needs BaseSystem.cdr in $OUT
# (get-basesystem.sh). Tries each ROM and each disk bus macOS might have a driver for.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-qemu}; cd "$OUT"
swiftc -O -o vzefi "$here/../vzefi/main.swift" -framework Virtualization -framework AppKit
codesign -f -s - --entitlements "$here/../vzefi/vz.entitlements" vzefi

python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz --log file >/dev/null
runs="apple:virtio apple:nvme apple:usb"
[ -n "${FW:-}" ] && [ -f "$FW/OVMF.fd" ] && runs="$runs ovmf:virtio ovmf:nvme"
for run in $runs; do
  romname=${run%%:*} bus=${run##*:}; rom=""
  [ "$romname" = ovmf ] && rom="--rom $FW/OVMF.fd"
  echo "== VZ EFI ($romname ROM), recovery on $bus"
  rm -f oc-vz.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD \
    -format UDTO -srcfolder oc-vz oc-vz
  mkdir -p "shots-vz-$romname-$bus"; rm -f vars-vz.bin
  "$here/shots.sh" 5901 "shots-vz-$romname-$bus" "${SECS:-120}" &
  ./vzefi --vars vars-vz.bin --disk oc-vz.cdr,virtio --disk "BaseSystem.cdr,ro,$bus" \
    --console "console-vz-$romname-$bus.log" --seconds "${SECS:-120}" --vnc 5901 $rom \
    2>&1 | tee "vz-$romname-$bus.log"
  # OpenCore's own log lands on the ESP.
  if dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage oc-vz.cdr | awk '/Windows_FAT|Microsoft|EFI/ {print $1}' | tail -1); then
    mp=$(mktemp -d); mount -t msdos "$dev" "$mp" 2>/dev/null && cp "$mp"/opencore-*.txt . 2>/dev/null && \
      for f in opencore-*.txt; do mv "$f" "oc-vz-$romname-$bus-$f"; done
    umount "$mp" 2>/dev/null; hdiutil detach -quiet "${dev%s*}" || true
  fi
  ls "oc-vz-$romname-$bus-"* 2>/dev/null && tail -15 "oc-vz-$romname-$bus-"opencore-*.txt
  echo "-- console bytes: $(wc -c < "console-vz-$romname-$bus.log")"; head -c 2000 "console-vz-$romname-$bus.log" | cat -v | tail -30
  echo "-- screen text"; "$here/ocr.sh" "shots-vz-$romname-$bus" | cut -c1-160 | tail -60
done
