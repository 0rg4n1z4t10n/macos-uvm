#!/bin/bash
# Experiment: can Virtualization.framework on an Intel Mac run OpenCore and
# boot x86_64 macOS (this runner's recoveryOS)? Needs BaseSystem.cdr in $OUT
# (get-basesystem.sh). Tries each ROM and each disk bus macOS might have a driver for.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-qemu}; cd "$OUT"
# SIP is off on these runners: ask the unified log to keep private data,
# so VZ's own error text is not "<private>".
if csrutil status 2>/dev/null | grep -qi disabled; then
  sudo mkdir -p /Library/Preferences/Logging
  sudo defaults write /Library/Preferences/Logging/com.apple.system.logging Enable-Private-Data -bool true
  sudo log config --mode "private_data:on" 2>/dev/null || true
  sudo killall -9 logd 2>/dev/null || true; sleep 2
fi
swiftc -O -o vzefi "$here/../vzefi/main.swift" -framework Virtualization -framework AppKit
codesign -f -s - --entitlements "$here/../vzefi/vz.entitlements" vzefi

# OpenCore variants: base, and pm (no CPU power-management MSRs, one CPU),
# since the kernel is where VZ gives up.
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-base --log file,screen >/dev/null
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-pm --log file,screen --dummy-pm \
  --quirk AppleXcpmCfgLock --quirk AppleCpuPmCfgLock --extra-boot-args "cpus=1" >/dev/null
# VZ dies in its instruction emulator ("FIXME") once XNU runs: some MMIO
# access uses an instruction VZ can't decode. Suspect: the kernel's
# framebuffer console. nov: no verbose text console, no OpenCore screen log.
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-nov --log file --boot-args "keepsyms=1" >/dev/null
# Without a graphics device VZ runs on (no crash), but OpenCore's built-in
# renderer needs a GOP; noscreen uses the firmware's text output instead.
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-noscreen --log file --text-renderer SystemText >/dev/null
# novc: keep the GOP for OpenCore and boot.efi, but stop XNU's video console
# from touching the framebuffer (VZ traps on its writes there).
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-novc --log file,screen --kernel-ret _initialize_screen >/dev/null
# romname:bus:gfx:ocv[:novnc]; novnc leaves VZ's private VNC server off, in
# case it is what trips VZ once the kernel takes over the framebuffer.
# gfx none: no graphics device at all, so the kernel has no framebuffer.
# VZ's emulator can't do "bt imm8, [mem]" (0f ba /4), which XNU uses on
# the xAPIC's MMIO registers. x2apic=1 makes XNU use the x2APIC MSRs (it
# only does that by itself under VMware).
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-x2 --log file --text-renderer SystemText --extra-boot-args "x2apic=1" >/dev/null
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-x2g --log file,screen --extra-boot-args "x2apic=1" >/dev/null
# x2apic=1 changed nothing (VZ likely offers no x2APIC). So patch the
# instruction: "bt dword [rax],16; jb" -> "test byte [rax+2],1; jnz"
# (same length, same bit, a form VZ's emulator may know).
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-bt --log file --text-renderer SystemText \
  --kernel-replace 0fba20100f82:f64002010f85 >/dev/null
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-vz-btg --log file,screen \
  --kernel-replace 0fba20100f82:f64002010f85 >/dev/null
runs=${VZ_RUNS:-"apple:virtio:none:bt apple:virtio:virtio:btg"}

for run in $runs; do
  IFS=: read -r romname bus gfx ocv novnc <<< "$run"; rom=""; vnc="--vnc 5901"
  { [ "$novnc" = novnc ] || [ "$gfx" = none ]; } && vnc=""
  [ "$romname" = ovmf ] && rom="--rom $FW/OVMF.fd"
  echo "== VZ EFI ($romname ROM), recovery on $bus, graphics $gfx, OpenCore $ocv"
  tag="$romname-$bus-$gfx-$ocv${novnc:+-$novnc}"
  rm -f "oc-$tag.cdr"; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD \
    -format UDTO -srcfolder "oc-vz-$ocv" "oc-$tag" || echo "hdiutil create failed"
  mkdir -p "shots-vz-$tag"; rm -f vars-vz.bin
  [ -n "$vnc" ] && "$here/shots.sh" 5901 "shots-vz-$tag" "${SECS:-120}" &
  # VZ's private GDB stub (VZ_GDB=1) samples vCPU 0 every 2 s; on Intel it
  # makes VZ fail to start, so it is off by default.
  gdb=""; sampler=""
  "$here/vzcatch.sh" "catch-$tag.txt" &
  catcher=$!
  if [ "${VZ_GDB:-0}" = 1 ]; then
    gdb="--gdb 5555"
    ( sleep 4; for i in $(seq 60); do
        printf "%3ss " $((4 + i * 2))
        lldb --batch -o "gdb-remote 127.0.0.1:5555" -o "register read rip cr0 cr3 cr4" -o "process detach" 2>&1 |
          grep -oE "(rip|cr0|cr3|cr4) = 0x[0-9a-f]+" | tr '\n' ' '; echo
        sleep 1.5
      done > "rip-$tag.txt" 2>&1 ) &
    sampler=$!
  fi
  ./vzefi $gdb --vars vars-vz.bin --disk "oc-$tag.cdr,virtio" --disk "BaseSystem.cdr,ro,$bus" \
    --console "console-vz-$tag.log" --seconds "${SECS:-120}" $vnc --gfx "$gfx" $rom \
    2>&1 | tee "vz-$tag.log"
  sleep 3; kill $catcher 2>/dev/null; echo "-- debugger on VZ's VM process"; cat "catch-$tag.txt.head" 2>/dev/null; grep -av "terminal type\|dumb terminal" "catch-$tag.txt" | sed -n '/stop reason = EXC/,$p' | head -150 | cut -c1-300
  if [ -n "$sampler" ]; then kill $sampler 2>/dev/null
    echo "-- vCPU 0 (GDB stub, every 2 s)"; grep -v "s $" "rip-$tag.txt" | tail -25; fi
  # Why VZ stopped the VM: its own log in the unified log.
  echo "-- Virtualization.framework log"
  log show --last 3m --info --debug --style compact --predicate 'process BEGINSWITH "com.apple.Virtualization"' 2>/dev/null |
    grep -vE "xpc:connection|SkyLight|CFPrefs|processmanager|CoreAnalytics|TCC|libsystem_info" | tail -40 | cut -c1-300
  # A crash of VZ's VM process leaves a report with the reason.
  sleep 5  # ReportCrash writes the report a few seconds after the crash
  for r in $(ls -t ~/Library/Logs/DiagnosticReports/*Virtualization*.ips /Library/Logs/DiagnosticReports/*Virtualization*.ips 2>/dev/null | head -2); do
    echo "-- crash report $r"; python3 "$here/ips.py" "$r" | grep -v "^ *[A-Z].*  *[0-9.]*[KMG] " | cut -c1-400
    "$here/vzsym.sh" "$r"
    mv "$r" "$r.seen" 2>/dev/null || true
  done
  # OpenCore's own log lands on the ESP.
  if dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "oc-$tag.cdr" | awk '/Windows_FAT|Microsoft|EFI/ {print $1}' | tail -1); then
    mp=$(mktemp -d); mount -t msdos "$dev" "$mp" 2>/dev/null && cp "$mp"/opencore-*.txt . 2>/dev/null && \
      for f in opencore-*.txt; do mv "$f" "oc-vz-$tag-$f"; done
    umount "$mp" 2>/dev/null; hdiutil detach -quiet "${dev%s*}" || true
  fi
  ls "oc-vz-$tag-"* 2>/dev/null && { grep -ahE "OCAK.*[Pp]atch|uvm:|GOP|Console" "oc-vz-$tag-"opencore-*.txt | head -12; tail -15 "oc-vz-$tag-"opencore-*.txt; }
  echo "-- console bytes: $(wc -c < "console-vz-$tag.log")"; head -c 2000 "console-vz-$tag.log" | cat -v | tail -30
  echo "-- screen text"; "$here/ocr.sh" "shots-vz-$tag" | cut -c1-160 | tail -60
  # A guest whose network came up asked VZ's NAT for a DHCP lease.
  echo "-- DHCP leases"; sudo cat /var/db/dhcpd_leases 2>/dev/null | grep -E "name|ip_address|lease" | tail -8
done
