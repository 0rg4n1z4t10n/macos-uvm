#!/bin/bash
# vm.sh start NAME ROOT.raw [XCODE_DISK.raw] | vm.sh wait NAME [SECONDS] | vm.sh stop NAME | vm.sh ip NAME
# One VM at a time, in uvm-vmm, left running in the background.
# Needs VMM, FW, OSXKVM. MEM (MiB), CPUS, HOURS_MAX (seconds), BOOT_ARGS, CSR.
set -uo pipefail
cmd=$1 name=$2
work=${VMDIR:-$OUT/vm}; mkdir -p "$work"; cd "$work" || exit 1
serial=$work/$name.serial
case $cmd in
  start)
    root=$3 disk=${4:-}
    MEM=${MEM:-8192} CPUS=${CPUS:-4}
    python3 "$VMM/ci/mkopencore.py" "$OSXKVM/OpenCore" "oc-$name" --product iMac19,1 --kexts "" --memory-mb "$MEM" \
      --log "" --csr "${CSR:-0xFEF}" --boot-args "keepsyms=1 debug=0x100 serial=3 ${BOOT_ARGS:-}" > "$name.oc.txt" || { cat "$name.oc.txt"; exit 1; }
    rm -f "$name-oc.cdr"; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD -format UDTO -srcfolder "oc-$name" "$name-oc"
    export UVM_VMM_SMC=1 UVM_VMM_TIMEOUT=${LIFE:-7200} UVM_T0; UVM_T0=$(python3 -c 'import time; print(time.time())')
    echo "$UVM_T0" > "$name.t0"
    rm -f stdin; mkfifo stdin; nohup tail -f /dev/null > stdin 2> /dev/null &
    sudo rm -f /var/db/dhcpd_leases
    mkdir -p "$name-fb"; rm -f "$name-fb"/*
    nohup sudo --preserve-env=UVM_VMM_SMC,UVM_VMM_TIMEOUT "$VMM/hv/build/uvm-vmm-core" -A -H -P -u -w -c "$CPUS" -m "${MEM}M" -s 0:0,hostbridge \
      -s 2,ahci-hd,"$work/$name-oc.cdr" -s 3,ahci-hd,"$root" ${disk:+-s 6,ahci-hd,"$disk"} \
      -s 4,fbuf,w=1280,h=800,dump="$work/$name-fb" -s 5,virtio-net -s 31,lpc -l com1,stdio \
      -f bootrom,"$FW/BHYVE.fd" < stdin 2> "$name.err" | nohup python3 "$VMM/ci/ts.py" "$serial" > /dev/null 2>&1 &
    sleep 2; pgrep -f build/uvm-vmm-core > /dev/null || { echo "VM did not start"; head -20 "$name.err"; exit 1; } ;;
  wait)
    for _ in $(seq "${3:-240}"); do
      grep -a "UVM-READY" "$serial" && exit 0
      grep -aq 'panic(' "$serial" && { echo "guest panic"; sleep 5; grep -a -A25 'panic(' "$serial" | cut -c1-200 | head -60; exit 1; }
      pgrep -f build/uvm-vmm-core > /dev/null || { echo "VM gone"; tail -20 "$name.err"; exit 1; }
      sleep 1
    done
    echo "no UVM-READY after ${3:-240} s"; tail -40 "$serial" | cut -c1-200; exit 1 ;;
  ip) grep -a "UVM-READY" "$serial" | tail -1 | sed 's/.*ip=//' ;;
  stop) . "$VMM/ci/stopvmm.sh"; sudo pkill -QUIT -f build/uvm-vmm-core; stopvmm uvm-vmm-core $$ ; pkill -f "tail -f /dev/null" ;;
esac
