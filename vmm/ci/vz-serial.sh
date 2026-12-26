#!/bin/bash
# The owner's edk2 issue 10576: does edk2's VirtioSerialDxe reach a
# Virtualization.framework serial console? Boots VZ's EFI into the UEFI shell,
# loads the drivers, writes a marker to every serial port, then powers off.
# Runs once with stock drivers and once with ours. Needs FW (build-edk2.sh
# output) and OSXKVM (for the UEFI shell).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-serial}; mkdir -p "$OUT"; cd "$OUT"
[ -x vzefi ] || { swiftc -O -o vzefi "$here/../vzefi/main.swift" -framework Virtualization -framework AppKit &&
  codesign -f -s - --entitlements "$here/../vzefi/vz.entitlements" vzefi; }
# stock/patched: Apple's own EFI ROM, drivers loaded from the shell.
# ovmf: our OVMF build (patched driver built in) as the ROM, shell loads nothing.
# VARIANTS (folders in $FW, as built by build-variants.sh) replaces the list.
for variant in ${VARIANTS:-stock patched debug ovmf ovmfcode}; do
  rom=""; drv=$variant
  if [ "$variant" = ovmf ]; then rom="--rom $FW/OVMF.fd"; drv=patched; fi
  if [ "$variant" = ovmfcode ]; then rom="--rom $FW/OVMF_CODE.fd"; drv=patched; fi
  [ -d "$FW/$drv" ] || { echo "== $variant: no $FW/$drv"; continue; }
  esp=esp-$variant; rm -rf "$esp"; mkdir -p "$esp/EFI/BOOT"
  cp "$OSXKVM/OpenCore/EFI/OC/Tools/Shell.efi" "$esp/EFI/BOOT/BOOTX64.EFI"
  cp "$FW/$drv/"*.efi "$FW/serialtest.efi" "$esp/"
  # Command output goes to the screen (seen over VNC); each step is also
  # logged to result.txt, so the last line there shows where a hang began.
  cat > "$esp/startup.nsh" <<'NSH'
@echo -off
fs0:
echo "== before loading drivers" > result.txt
serialtest.efi >> result.txt
echo "load Virtio10" >> result.txt
load Virtio10.efi
echo "load VirtioSerialDxe" >> result.txt
load VirtioSerialDxe.efi
echo "== after loading the serial driver" >> result.txt
serialtest.efi >> result.txt
echo "load TerminalDxe" >> result.txt
load TerminalDxe.efi
echo "== after loading TerminalDxe" >> result.txt
serialtest.efi >> result.txt
stall 1000000
reset -s
NSH
  rm -f "$esp.cdr"; hdiutil create -quiet -fs MS-DOS -volname ESP -size 32m -layout GPTSPUD -format UDTO -srcfolder "$esp" "$esp"
  rm -f vars-serial.bin
  echo "== $variant drivers"
  "$here/shots.sh" 5901 "shots-serial-$variant" 85 &
  # Host input: a line every second on the console's host side.
  rm -f "console-in-$variant"; mkfifo "console-in-$variant"
  (for i in $(seq 1 90); do printf 'UVM-HOST-IN-%02d\r\n' "$i"; sleep 1; done > "console-in-$variant") > /dev/null 2>&1 &
  feeder=$!
  [ -f "$FW/$drv/commit.txt" ] && cat "$FW/$drv/commit.txt"
  ./vzefi --vars vars-serial.bin --disk "$esp.cdr,virtio" --console "console-$variant.log" \
    --console-in "console-in-$variant" --seconds 90 --vnc 5901 $rom 2>&1 | tee "vz-serial-$variant.log"
  kill "$feeder" 2>/dev/null; wait "$feeder" 2>/dev/null
  dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "$esp.cdr" | awk '/Microsoft|Windows|EFI/ {print $1}' | tail -1)
  mp=$(mktemp -d)
  if [ -n "$dev" ] && mount -t msdos "$dev" "$mp"; then
    iconv -f UTF-16LE -t UTF-8 "$mp/result.txt" > "result-$variant.txt" 2>/dev/null || cp "$mp/result.txt" "result-$variant.txt"
    umount "$mp"
  fi
  hdiutil detach -quiet "${dev%s*}" 2>/dev/null || true
  echo "-- shell output ($variant)"; cat "result-$variant.txt" 2>/dev/null || echo "(no result.txt)"
  echo "-- screen text ($variant)"; "$here/ocr.sh" "shots-serial-$variant" | cut -c1-160
  echo "-- console bytes ($variant): $(wc -c < "console-$variant.log")"; head -c 600 "console-$variant.log" | cat -v; echo
done
