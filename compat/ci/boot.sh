#!/bin/bash
# Boot Apple's recovery image of one macOS version and report how far it got.
# boot.sh qemu|uvm VERSION [VARIANT...]
# IMAGE=installed boots an installed system (installdisk.sh) instead.
# Needs WORK (from setup.sh), VMM, and FW (firmware dir) for uvm.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
hv=$1 ver=$2; shift 2
SECS=${SECS:-300}
MEM=${MEM:-4096} CPUS=${CPUS:-4}
osxkvm=$WORK/osx-kvm
field() { python3 -c 'import json,sys
v=next(x for x in json.load(open(sys.argv[1])) if x["version"]==sys.argv[2])
for k in sys.argv[3].split("."): v=v.get(k,"") if isinstance(v,dict) else ""
print(" ".join(v) if isinstance(v,list) else json.dumps(v) if isinstance(v,dict) else v)' "$here/../versions.json" "$ver" "$1"; }
variant() { python3 -c 'import json,sys
v=json.load(open(sys.argv[1])).get(sys.argv[2],{}).get(sys.argv[3],"")
print(v if isinstance(v,str) else json.dumps(v))' "$here/../variants.json" "$1" "$2"; }
now() { python3 -c 'import time; print(time.time())'; }

dir=$WORK/$ver; mkdir -p "$dir"; cd "$dir" || exit 1
if [ ! -f base.raw ] && [ "${IMAGE:-recovery}" = installed ]; then
  "$here/installdisk.sh" "$ver" "$PWD/base.raw" || { echo "::notice title=macOS $ver on $hv::no installed disk"; exit 1; }
elif [ ! -f base.raw ] && [ -n "$(field update)" ]; then
  "$here/updatedisk.sh" "$ver" "$PWD/base.raw" || exit 1
elif [ ! -f base.raw ]; then
  python3 "$here/fetch.py" "$ver" . || exit 1
  hdiutil convert -quiet recovery.dmg -format UDTO -o base || exit 1
  rm -f recovery.dmg
  python3 "$here/todisk.py" base.cdr base.raw; case $? in 3) mv base.cdr base.raw ;; 0) rm -f base.cdr ;; *) exit 1 ;; esac
  [ -z "$(field rewrite)" ] || "$here/rewrite.sh" base.raw "$(field rewrite)" || exit 1
fi

osk=()
if [ "$hv" = qemu ]; then
  clang -O2 -o "$WORK/smc-osk" "$VMM/tools/smc-osk.c" -framework IOKit 2>/dev/null && "$WORK/smc-osk" "$WORK/osk.bin" &&
    osk=(-device "isa-applesmc,osk=$(cat "$WORK/osk.bin")")
  rm -f "$WORK/osk.bin"
fi

# The VM has an Apple SMC of its own, so OpenCore injects no kexts.
kexts=""
[ "$hv" = qemu ] && [ ${#osk[@]} = 0 ] && kexts=Lilu,VirtualSMC

mac=52:54:00:75:76:6d
case $hv-$(field nic) in qemu-virtio) nic=virtio-net-pci ;; qemu-e1000) nic=e1000-82545em ;; uvm-virtio) nic=virtio-net ;; *) nic=e1000 ;; esac
# The test disks name their root by number, and two disks come up in any order,
# so there OpenCore goes on the first partition of the one disk.
one=$(field update)
ocqemu=(-drive id=oc,if=none,format=raw,snapshot=on,file=oc.cdr -device ide-hd,bus=sata.0,drive=oc) ocuvm=(-s "2,ahci-hd,$PWD/oc.cdr")
[ -z "$one" ] || { ocqemu=(); ocuvm=(); }
dhcp() { # did the guest ask for an address (QEMU) or get one (vmnet)
  if [ "$hv" = qemu ]; then python3 "$here/pcap.py" net.pcap; else sudo cat /var/db/dhcpd_leases 2>/dev/null | tr -d '\n\t'; fi
}

start_qemu() { # cpu tag
  cp "$osxkvm/OVMF_VARS-1920x1080.fd" vars.fd; rm -f mon.sock
  qemu-system-x86_64 -accel hvf -cpu "$1" -machine q35 -m "$mem" -smp "$CPUS,cores=2,sockets=1" \
    ${osk[@]+"${osk[@]}"} -smbios type=2 \
    -drive "if=pflash,format=raw,readonly=on,file=$osxkvm/OVMF_CODE_4M.fd" -drive if=pflash,format=raw,file=vars.fd \
    -device ich9-ahci,id=sata \
    ${ocqemu[@]+"${ocqemu[@]}"} \
    -drive id=bs,if=none,format=raw,snapshot=on,file=base.raw -device ide-hd,bus=sata.1,drive=bs \
    -device "$vga" -device ich9-usb-ehci1,id=ehci -device usb-kbd,bus=ehci.0 -device usb-tablet,bus=ehci.0 \
    -netdev user,id=n0,hostfwd=tcp:127.0.0.1:17071-:7070 -device "$nic,netdev=n0,mac=$mac" -object filter-dump,id=dump,netdev=n0,file=net.pcap \
    -display none -serial stdio -monitor unix:mon.sock,server,nowait 2> "err-$2.log" |
    python3 "$VMM/ci/ts.py" "serial-$2.log" &
}
start_uvm() { # tag
  sudo rm -f /var/db/dhcpd_leases
  export UVM_VMM_SMC=1 UVM_VMM_TRACE=10 UVM_VMM_TIMEOUT=$((SECS + 20))
  rm -f stdin; mkfifo stdin; tail -f /dev/null > stdin 2>/dev/null & stdin_pid=$!
  [ -n "${NETTRACE:-}" ] && export UVM_VMM_E1000_TRACE=1
  sudo --preserve-env=UVM_VMM_SMC,UVM_VMM_TRACE,UVM_VMM_TIMEOUT,UVM_VMM_E1000_TRACE "$VMM/hv/build/uvm-vmm-core" -A -H -P -u -w -c "$CPUS" -m "${mem}M" -s 0:0,hostbridge \
    ${ocuvm[@]+"${ocuvm[@]}"} -s 3,ahci-hd,"$PWD/base.raw" \
    -s 4,fbuf,w=1280,h=800,dump="$PWD/shots-$1" -s "5,$nic" -s 31,lpc -l com1,stdio \
    -f bootrom,"$FW/BHYVE.fd" < stdin 2> "err-$1.log" | python3 "$VMM/ci/ts.py" "serial-$1.log" &
}
frame() { # tag -> newest screen as PNG
  if [ "$hv" = qemu ]; then
    echo "screendump $PWD/shots-$1/now.ppm" | nc -U -w 1 mon.sock > /dev/null 2>&1
  else
    local f; f=$(ls -t "shots-$1"/fb-*.ppm 2>/dev/null | sed -n 2p); [ -n "$f" ] && cp "$f" "shots-$1/now.ppm"
  fi
  [ -s "shots-$1/now.ppm" ] && sips -s format png "shots-$1/now.ppm" --out "last-$1.png" > /dev/null 2>&1
}
attach() { # name file: put a file in the job log, for joblog readers without artifact access
  [ -s "$2" ] && { echo "@@FILE $1"; base64 -b 4000 -i "$2" | sed 's/^/@@/'; echo "@@END"; }
}

# Every serial byte costs a VM exit: a verbose boot takes about twice as long.
# Up to 10.12 a quiet kernel says nothing on the serial port, and a verbose one
# leaves the screen on its early text.
if [ -n "${VERBOSE:-}" ]; then oclog=serial args="-v keepsyms=1 debug=0x108 serial=3 msgbuf=1048576"; else oclog="" args="keepsyms=1 debug=0x100 serial=3"; fi

result=1
for var in ${@:-$(field "try.$hv")}; do
  tag=$var; rm -rf "shots-$tag"; mkdir -p "shots-$tag"; rm -f "last-$tag.png" "serial-$tag.log"
  mem=$(variant "$var" mem); mem=${mem:-$MEM}
  product=$(variant "$var" product); product=${product:-$(field product)}; vga=$(variant "$var" vga); vga=${vga:-VGA}
  echo "== $(date -u +%H:%M:%S) macOS $ver on $hv, $var ($product, $CPUS vCPUs, $mem MB)"
  python3 "$VMM/ci/mkopencore.py" "$osxkvm/OpenCore" "oc-$tag" --product "$product" --scan-policy 0x301 --kexts "$kexts" \
    $([ "$hv" = uvm ] && echo --memory-mb "$mem") \
    --log "$oclog" --boot-args "$args $(field boot_args) $(variant "$var" boot_args)" > /dev/null
  python3 "$here/tweak.py" "oc-$tag/EFI/OC/config.plist" "{\"PlatformInfo\": {\"Generic\": {\"SystemUUID\": \"$(uuidgen)\"}}}"
  oc=$(field opencore); [ -n "$oc" ] && python3 "$here/tweak.py" "oc-$tag/EFI/OC/config.plist" "$oc"
  oc=$(variant "$var" opencore); [ -n "$oc" ] && python3 "$here/tweak.py" "oc-$tag/EFI/OC/config.plist" "$oc"
  if [ -n "${OCDEBUG:-}" ]; then
    z=$WORK/opencore-debug.zip
    [ -f "$z" ] || curl -fsSL -o "$z" https://github.com/acidanthera/OpenCorePkg/releases/download/1.0.6/OpenCore-1.0.6-DEBUG.zip
    echo "b6c527ee3d064b4b6e66a2eddd8dac8aa2a504c87bb08d64b25a9ac9c96948b2  $z" | shasum -a 256 -c - || exit 1
    rm -rf ocd; mkdir ocd; unzip -q "$z" 'X64/EFI/OC/*' -d ocd; cp ocd/X64/EFI/OC/OpenCore.efi "oc-$tag/EFI/OC/"
    for f in "oc-$tag"/EFI/OC/Drivers/*.efi; do cp "ocd/X64/EFI/OC/Drivers/$(basename "$f")" "$f"; done
    python3 "$here/tweak.py" "oc-$tag/EFI/OC/config.plist" '{"Misc": {"Debug": {"DisplayLevel": 2151678018}}}'
  fi
  for _ in 1 2 3 4; do rm -f oc.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD -format UDTO -srcfolder "oc-$tag" oc; [ -s oc.cdr ] && break; sleep 3; done
  [ -z "$one" ] || python3 "$here/putoc.py" oc.cdr base.raw || exit 1
  UVM_T0=$(now); export UVM_T0; stdin_pid=""
  if [ "$hv" = qemu ]; then start_qemu "$(variant "$var" cpu)" "$tag"; else start_uvm "$tag"; fi
  pid=$! gui="" why="time limit"
  next=30 began=$SECONDS
  while i=$((SECONDS - began)); ((i < SECS)); do
    sleep 1
    kill -0 $pid 2>/dev/null || { why="VM exited at ${i}s"; break; }
    grep -qaE 'panic\(' "serial-$tag.log" 2>/dev/null && { why="panic at ${i}s"; sleep 6; break; }
    grep -qa 'UVM-RC-ALIVE' "serial-$tag.log" && { gui=$i why="launchd ran our first program at ${i}s"; break; }
    [ -n "${VERBOSE:-}" ] && ((i >= 240)) && ! grep -qa 'Darwin Kernel Version' "serial-$tag.log" && { why="no kernel after ${i}s"; break; }
    if ((i >= next)); then
      next=$((i + 10))
      frame "$tag"; "$WORK/ocr" "last-$tag.png" > ocr.txt 2>/dev/null
      if (($(wc -l < ocr.txt) < 40)) && grep -qE "macsetup|English|Utilities|Reinstall|Continue|Language|language|Select your|mouse|Mouse|keyboard|Keyboard|Install" ocr.txt; then gui=$i why="recovery screen at ${i}s"; break; fi
    fi
  done
  net=""
  [ -n "$gui" ] && for _ in 1 2 3 4 5 6; do net=$(dhcp); [ -n "$net" ] && break; sleep 5; done
  if [ -n "$gui" ] && [ "${IMAGE:-recovery}" = installed ]; then
    at=127.0.0.1:17071; [ "$hv" = uvm ] && at=$(sed -E 's/.*ip_address=([0-9.]+).*/\1/' <<< "$net"):7070
    echo "-- agent in the guest, at $at"; python3 "$here/../agent/test.py" "$at" 2>&1 | tail -15; sleep 20
  fi
  frame "$tag"
  if [ "$hv" = qemu ]; then echo quit | nc -U -w 1 mon.sock > /dev/null 2>&1; sleep 2; pkill -f qemu-system-x86_64
  else . "$VMM/ci/stopvmm.sh"; sudo pkill -QUIT -f build/uvm-vmm-core; stopvmm uvm-vmm-core $pid; kill "$stdin_pid" 2>/dev/null; fi
  wait $pid 2>/dev/null
  case $why in "VM exited"*) echo "-- end of the VMM's own log"; tail -25 "err-$tag.log" | cut -c1-200 ;; esac
  python3 "$here/stage.py" "serial-$tag.log" "$ver" "$hv" "$var" "$gui" "$why" "$nic: ${net:-nothing}" | tee result.txt
  echo "::notice title=macOS $ver on $hv ($var)::$(sed 's/^RESULT //' result.txt)"
  echo "-- screen"; "$WORK/ocr" "last-$tag.png" 2>/dev/null | cut -c1-150 | tail -45
  echo "-- serial, last lines"; tail -40 "serial-$tag.log" | cut -c1-200
  echo "-- VMM messages"; grep -v "^e82545\|vmx_set_ctlreg\|uvm-vmm: \(vcpu\|ahci\|ioapic\)\|fbuf:" "err-$tag.log" 2>/dev/null | sed 30q
  grep -c "^e82545" "err-$tag.log"; grep "^e82545" "err-$tag.log" | awk -v m="${NETTRACE:-0}" '!n[$0]++ && c++ < m'
  grep "picture changed" "err-$tag.log" | awk '{print $5}' | tr '\n' ' ' | cut -c1-600; echo; grep "fbuf: [Bh]" "err-$tag.log" | tail -4; grep "uvm-vmm: vcpu" "err-$tag.log" | tail -4
  sips -Z 900 -s format jpeg -s formatOptions 55 "last-$tag.png" --out "last-$tag.jpg" > /dev/null 2>&1
  attach "$ver-$hv-$tag.jpg" "last-$tag.jpg"
  gzip -9kf "serial-$tag.log"; attach "$ver-$hv-$tag.serial.gz" "serial-$tag.log.gz"
  rm -rf "shots-$tag"
  [ -n "$gui" ] && { result=0; break; }
done
cd "$WORK" && rm -rf "$dir"
exit $result
