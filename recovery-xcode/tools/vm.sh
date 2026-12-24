#!/bin/bash
# vm.sh start ROOT.raw [DISK[,ro]...] | wait [SECONDS] | stop
# Boot a recovery root (mkroot.sh) in uvm-vmm in the background, with more
# disks (images, or /dev/rdiskN read-only) and a vmnet network card. State in
# $OUT/vm, laid out as the VMM's vm-up.sh does, so its vmsh.py works.
# Needs VMM, FW, OSXKVM. MEM (MiB), CPUS, LIFE (seconds), BOOT_ARGS, OC_FLAGS,
# VMM_FLAGS (default -P; -x for x2APIC).
set -uo pipefail
VMDIR=${VMDIR:-$OUT/vm}; mkdir -p "$VMDIR/fb"; cd "$VMDIR" || exit 1
CORE=$VMM/hv/build/uvm-vmm-core
. "$VMM/ci/stopvmm.sh"
case $1 in
  start)
    shift; root=$1; shift
    pgrep -f "$CORE" > /dev/null && { echo "a VM is already running"; exit 1; }
    MEM=${MEM:-8192} CPUS=${CPUS:-4}; echo "$MEM" > mem
    rm -rf ocdir; python3 "$VMM/ci/mkopencore.py" "$OSXKVM/OpenCore" ocdir --memory-mb "$MEM" --csr 0xFEF \
      --boot-args "${BOOT_ARGS-serial=3}" --log="${OC_LOG-serial}" ${OC_FLAGS:-} > oc.txt || { cat oc.txt; exit 1; }
    rm -f oc.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD -format UDTO -srcfolder ocdir oc
    disks=() slot=5
    for x in "$@"; do disks+=(-s "$slot,ahci-hd,$x"); slot=$((slot + 1)); done
    cp "$FW/BHYVE.fd" fw.fd; rm -f stdin serial.log vmm.err fb/*; mkfifo stdin
    nohup sleep 100000 > stdin 2> /dev/null & echo $! > stdin-holder.pid
    sudo rm -f /var/db/dhcpd_leases
    export UVM_VMM_TRACE=60 UVM_VMM_TIMEOUT=${LIFE:-14000} UVM_T0; UVM_T0=$(python3 -c 'import time; print(time.time())')
    nohup sudo --preserve-env=UVM_VMM_TRACE,UVM_VMM_TIMEOUT "$CORE" -A -H ${VMM_FLAGS--P} -u -w -c "$CPUS" -m "${MEM}M" -s 0:0,hostbridge \
      -s 2,ahci-hd,"$PWD/oc.cdr" -s 3,ahci-hd,"$root" ${disks[@]+"${disks[@]}"} \
      -s 4,fbuf,w=1280,h=800,dump="$PWD/fb" -s 20,virtio-net -s 31,lpc -l com1,stdio -f bootrom,"$PWD/fw.fd" \
      < stdin 2> vmm.err | nohup python3 "$VMM/ci/ts.py" serial.log > /dev/null 2>&1 & ;;
  wait)
    for i in $(seq "${2:-240}"); do
      sleep 1
      grep -aq "UVM-SHELL ready" serial.log 2> /dev/null && break
      grep -aq 'panic(' serial.log 2> /dev/null && { sleep 5; grep -a -A25 'panic(' serial.log | cut -c1-220 | head -50; break; }
      [ "$i" -gt 5 ] && ! pgrep -f "$CORE" > /dev/null && { echo "uvm-vmm exited"; tail -20 vmm.err; break; }
      case $i in 45|90) grep -aq "Darwin Kernel\|UVM-INIT" serial.log || { echo "no kernel after $i s: Enter at OpenCore's menu"; printf '\r' > stdin; } ;; esac
    done
    python3 "$VMM/ci/milestones.py" serial.log
    grep -aq "UVM-SHELL ready" serial.log || { tail -40 serial.log | cut -c1-200; exit 1; } ;;
  stop)
    sudo pkill -QUIT -f "$CORE"; stopvmm "$CORE" ""; kill "$(cat stdin-holder.pid 2> /dev/null)" 2> /dev/null; true ;;
esac
