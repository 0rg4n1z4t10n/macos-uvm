#!/bin/bash
# Boot this runner's macOS recoveryOS in uvm-vmm: bhyve UEFI -> OpenCore ->
# boot.efi -> XNU, timed from the serial console. Needs FW and OSXKVM.
# RUNS: boots to try, each NAME:MEM:VCPUS[:extra mkopencore flags, comma-separated].
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
VMM=${VMM:-$here/../hv/build/uvm-vmm-core}
OUT=${OUT:-$PWD/out-vmm}; mkdir -p "$OUT"; cd "$OUT"
SECS=${SECS:-150}
. "$here/stopvmm.sh"
"$here/get-basesystem.sh"
runs=${RUNS:-"fulllog4:4G:4:--boot-args=serial=3"}
for run in $runs; do
  IFS=: read -r name mem ncpu extra <<< "$run"
  tag="macos-$name"
  # CPUs come from the VMM's SSDT; --no-platform also leaves memory to its SMBIOS
  platform="--memory-mb $(( ${mem%G} * 1024 ))"
  case ",$extra," in *,--no-platform,*) platform=""; extra=${extra//--no-platform/} ;; esac
  # --smc: the VMM's own Apple SMC (host's keys) instead of OpenCore's Lilu + VirtualSMC
  unset UVM_VMM_SMC
  case ",$extra," in *,--smc,*) export UVM_VMM_SMC=1; extra=$(echo ",$extra," | sed 's/,--smc,/,--kexts=,/; s/^,//; s/,$//') ;; esac
  fwfile=BHYVE
  case ",$extra," in *,--fw=*) fwfile=$(echo ",$extra," | sed 's/.*,--fw=\([^,]*\),.*/\1/'); extra=$(echo ",$extra," | sed 's/,--fw=[^,]*//; s/^,//; s/,$//') ;; esac
  cp "$FW/$fwfile.fd" fw.fd
  python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" "oc-$tag" $platform ${extra//,/ } >/dev/null
  rm -f oc.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD \
    -format UDTO -srcfolder "oc-$tag" oc
  echo "== uvm-vmm: bhyve UEFI -> OpenCore -> macOS recovery, $ncpu vCPUs, $mem, $name"
  mkdir -p "fb-$tag"
  export UVM_VMM_TRACE=10 UVM_VMM_TIMEOUT=$((SECS + 15))  # the core powers itself off
  # The core wants a stdin it can kevent(); give it a FIFO held open by a tail
  # whose output goes nowhere else, so nothing keeps this step's pipe open.
  rm -f vmm-stdin; mkfifo vmm-stdin; tail -f /dev/null > vmm-stdin 2>/dev/null & stdin_pid=$!
  export UVM_T0=$(python3 -c 'import time; print(time.time())')
  # NET=1: a virtio-net card on vmnet (shared/NAT, host DHCP), which needs root
  asroot=(); [ -n "${NET:-}" ] && asroot=(sudo --preserve-env=UVM_VMM_SMC,UVM_VMM_TRACE,UVM_VMM_TIMEOUT,UVM_T0)
  ${asroot[@]+"${asroot[@]}"} "$VMM" -A -H -P -u -w -c "$ncpu" -m "$mem" -s 0:0,hostbridge ${NET:+-s 6,virtio-net} \
    -s 2,ahci-hd,"$PWD/oc.cdr" -s 3,ahci-hd,"${DISK:-$PWD/BaseSystem.cdr}" ${DISK2:+-s 5,ahci-hd,"$DISK2"} \
    -s 4,fbuf,w=1280,h=800,dump="$PWD/fb-$tag" -s 31,lpc -l com1,stdio \
    -f bootrom,"$PWD/fw.fd" < vmm-stdin 2> "vmm-$tag.err" | python3 "$here/ts.py" "serial-$tag.log" &
  pid=$!
  for i in $(seq "$SECS"); do
    sleep 1
    grep -qE 'panic\(' "serial-$tag.log" 2>/dev/null && { echo "panic at ${i}s"; sleep 5; break; }
    kill -0 $pid 2>/dev/null || { echo "uvm-vmm exited at ${i}s"; break; }
  done
  stopvmm "$VMM" $pid; kill $stdin_pid 2>/dev/null; wait $stdin_pid 2>/dev/null
  python3 "$here/milestones.py" "serial-$tag.log" | tee "milestones-$tag.txt"
  for f in "fb-$tag"/*.ppm; do [ -f "$f" ] && sips -s format png "$f" --out "${f%.ppm}.png" >/dev/null 2>&1 && rm "$f"; done
  last=$(ls "fb-$tag"/*.png 2>/dev/null | sort | tail -1)
  [ -n "$last" ] && cp "$last" "last-$tag.png" && sips -Z 960 "last-$tag.png" >/dev/null 2>&1
  for t in 030 060 090 120 180; do [ -f "fb-$tag/fb-$t.png" ] && cp "fb-$tag/fb-$t.png" "at$t-$tag.png" && sips -Z 640 "at$t-$tag.png" >/dev/null 2>&1; done
  echo "-- screen text, last frame ($last)"; [ -n "$last" ] && "$here/ocr.sh" "$last" | cut -c1-160
  echo "-- kernel log"; sed -n '/Darwin Kernel/,$p' "serial-$tag.log" | cut -c1-200 | head -80
  grep -q "UVM-INIT" "serial-$tag.log" && { echo "-- uvm init output"; sed -n '/UVM-INIT pid/,$p' "serial-$tag.log" | grep -v "com.apple.xpc.launchd|" | cut -c1-200 | head -250; }
  echo "-- serial tail"; tail -15 "serial-$tag.log" | cut -c1-200
  echo "-- screen changes (s since VM start)"; grep "picture changed" "vmm-$tag.err" | awk '{print $5}' | tr '\n' ' ' | fold -w 150; echo
  echo "-- stderr"; grep -v "vmx_set_ctlreg\|uvm-vmm: vcpu\|fbuf: BAR\|picture changed" "vmm-$tag.err" | head -25; grep "uvm-vmm: vcpu" "vmm-$tag.err" | tail -8
done
