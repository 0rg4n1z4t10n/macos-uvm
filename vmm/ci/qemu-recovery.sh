#!/bin/bash
# Baseline experiment: boot this runner's own macOS recoveryOS (BaseSystem)
# under QEMU with hvf and OpenCore, and time it from the serial log.
# Needs: OSXKVM=path to an OSX-KVM checkout (OVMF + OpenCore files), qemu.
# Writes everything to $OUT (default ./out-qemu).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-qemu}; mkdir -p "$OUT"; cd "$OUT"
SECS=${SECS:-150}

if [ ! -f BaseSystem.cdr ]; then
  dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}')
  src=""
  if [ -n "$dev" ] && sudo diskutil mount "$dev" >/dev/null 2>&1; then
    mp=$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')
    src=$(sudo find "$mp" -maxdepth 3 -name BaseSystem.dmg | head -1)
  fi
  if [ -z "$src" ]; then
    echo "no local recovery image; fetching from Apple's recovery service"
    python3 "$OSXKVM/fetch-macOS-v2.py" -s sequoia -o "$OUT/rec" >/dev/null
    src=$OUT/rec/BaseSystem.dmg
  fi
  echo "recovery image: $src ($(sudo du -h "$src" | cut -f1))"
  sudo cp "$src" BaseSystem.dmg && sudo chown "$USER" BaseSystem.dmg
  hdiutil convert -quiet BaseSystem.dmg -format UDTO -o BaseSystem
  rm BaseSystem.dmg
fi

python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-dir
rm -f oc.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD \
  -format UDTO -srcfolder oc-dir oc
cp "$OSXKVM/OVMF_CODE_4M.fd" code.fd

osk=()
if clang -O2 -o smc-osk "$here/../tools/smc-osk.c" -framework IOKit 2>/dev/null && ./smc-osk osk.bin; then
  osk=(-device "isa-applesmc,osk=$(cat osk.bin)")
fi

run() { # name cpu
  local name=$1 cpu=$2
  cp "$OSXKVM/OVMF_VARS-1920x1080.fd" vars.fd
  rm -f mon.sock
  echo "== run $name: -cpu $cpu"
  export UVM_T0=$(python3 -c 'import time; print(time.time())')
  qemu-system-x86_64 -accel hvf -cpu "$cpu" -machine q35 -m 4096 -smp 4,cores=2,sockets=1 \
    "${osk[@]}" -smbios type=2 \
    -drive if=pflash,format=raw,readonly=on,file=code.fd -drive if=pflash,format=raw,file=vars.fd \
    -device ich9-ahci,id=sata \
    -drive id=oc,if=none,format=raw,snapshot=on,file=oc.cdr -device ide-hd,bus=sata.0,drive=oc \
    -drive id=bs,if=none,format=raw,snapshot=on,file=BaseSystem.cdr -device ide-hd,bus=sata.1,drive=bs \
    -device VGA -device qemu-xhci -device usb-kbd -device usb-tablet \
    -display none -serial stdio -monitor unix:mon.sock,server,nowait \
    2> "qemu-$name.err" | python3 "$here/ts.py" "serial-$name.log" &
  local pid=$!
  for i in $(seq "$SECS"); do
    sleep 1
    if (( i % 10 == 0 )) && [ -S mon.sock ]; then
      echo "screendump shot-$name-$(printf %03d "$i").ppm" | nc -U -w 1 mon.sock >/dev/null 2>&1 || true
    fi
    grep -qE 'panic\(' "serial-$name.log" 2>/dev/null && { echo "panic at ${i}s"; break; }
    kill -0 $pid 2>/dev/null || { echo "qemu exited at ${i}s"; break; }
  done
  echo quit | nc -U -w 1 mon.sock >/dev/null 2>&1 || true
  sleep 2; pkill -f qemu-system-x86_64 || true; wait $pid 2>/dev/null || true
  python3 "$here/milestones.py" "serial-$name.log" | tee "milestones-$name.txt"
  tail -5 "qemu-$name.err" || true
}

run host host
run skylake "Skylake-Client,-hle,-rtm,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+aes,+xsave,+xsaveopt"
for f in shot-*.ppm; do [ -f "$f" ] && sips -s format png "$f" --out "${f%.ppm}.png" >/dev/null 2>&1 && rm "$f"; done
rm -f osk.bin smc-osk
ls -la
