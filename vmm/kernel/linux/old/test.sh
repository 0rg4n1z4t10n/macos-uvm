#!/bin/bash
# Starts an older kernel in our VMM with KVM: the plain file and one with drivers inside, as Apple packs them, without and with each of
# the VMM's changes to the kernel. Usage: VMM=uvm-vmm-core test.sh WORKDIR MODEL [ROUNDS]
# WORKDIR holds kernel and init. MODEL is UVM_VMM_CPU_MODEL (306a9 for an Ivy Bridge); an empty one shows a Penryn.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) work=$(cd "$1" && pwd -P) rounds=${3:-10} failed=0
[ -z "$2" ] || export UVM_VMM_CPU_MODEL=$2
# Up to 10.14 serial=3 alone prints nothing: debug=8 opens the port.
export UVM_VMM_STACK=1 RAW=1 MEM=${MEM:-4096} SECS=30
mkdir -p "$work/packed"
others=$(for i in $(seq 60); do echo "<dict><key>CFBundleIdentifier</key><string>org.uvm.usb$i</string><key>CFBundleVersion</key><string>1.0</string><key>_PrelinkBundlePath</key><string>/System/Library/Extensions/usb$i.kext</string><key>IOKitPersonalities</key><dict><key>usb</key><dict><key>CFBundleIdentifier</key><string>org.uvm.usb$i</string><key>IOClass</key><string>UVMAbsent$i</string><key>IOProviderClass</key><string>IOUSBDevice</string></dict></dict></dict>"; done)
"$here/../boot/mkprelink.py" "$work/kernel" "$work/packed/kernel" <(echo "$others")
printf '%s\n' org.uvm.moved com.apple.kpi.{bsd,iokit,libkern,mach} > "$work/kept.txt"

try() {
	local name=$1 folder=$2 args="debug=8 $3" log status=0
	shift 3
	log=$(env "$@" "$here/../boot/vmm-try.sh" "$folder" "$work/init" "$args" 2>&1) || status=1
	if [ "$folder" = "$work/packed" ] && ! grep -q "UVM-KEXT [1-5]: runs where it was linked for" <<< "$log"; then status=1; fi
	if [ $status = 0 ]; then echo "ok    $name"; else echo "FAIL  $name"; failed=1; fi
	{ [ $status = 0 ] && [ -z "${SHOW:-}" ]; } || sed 's/^/      /' <<< "$log"
}
several() {
	local name=$1 n good=0 last=
	shift
	for ((n = 0; n < rounds; n++)); do
		last=$(try "$name" "$@")
		if [[ $last == ok* ]]; then good=$((good + 1)); else failed=1; fi
		[[ $last == ok* ]] || bad=$last
	done
	echo "$good of $rounds  $name"
	[ $good = "$rounds" ] || echo "$bad"
	bad=
}
bad=
for folder in "$work" "$work/packed"; do
	for smp in 1 4; do SHOW=1 try "${folder##*/}, $smp processors" "$folder" "" SMP=$smp; done
done
p=$work/packed
try "8 GB, memory used and locked" "$p" "uvm_press=1 uvm_touch=1" MEM=8192
SHOW=1 try "the APIC through MSRs, not memory" "$p" "-x2apic uvm_press=1"
SHOW=1 try "the same, without the wait before interrupts" "$p" "-x2apic uvm_press=1" UVM_VMM_FAST_IPI=1
for one in FRESH_MEMORY=1 FRESH_TABLES=1 PAGE_CHUNK=1 FAST_IPI=1 LAZY_TIMER=1 KEEP_KLD=1 FRESH_PANIC=1 WHOLE_NEST=1 CLOCK_LATER=1 LINKEDIT=0 PAGES_LATER=500 TRIM=1 LOWMEM=512 \
	SET=vm_page_bucket_count=131072 SET=preheat_min_bytes=32768:262144; do
	SHOW=1 try "UVM_VMM_$one" "$p" "" "UVM_VMM_$one"
done
SHOW=1 try "a shorter list of drivers" "$p" "" UVM_VMM_TRIM=1 "UVM_VMM_KEXTS=$work/kept.txt" "UVM_VMM_DROP_CLASSES=IOUSB*"
fast="delay_above_gb=1 nbuf=1024 lq_nslots=2"
all=(UVM_VMM_TRIM=1 "UVM_VMM_KEXTS=$work/kept.txt" UVM_VMM_LINKEDIT=0 UVM_VMM_LOWMEM=512 UVM_VMM_SET=vm_page_bucket_count=131072,preheat_min_bytes=32768:262144
	UVM_VMM_FAST_IPI=1 UVM_VMM_CLOCK_LATER=1 UVM_VMM_KEEP_KLD=1 UVM_VMM_FRESH_PANIC=1 UVM_VMM_WHOLE_NEST=1 UVM_VMM_PAGES_LATER=5000 UVM_VMM_PAGES_PRIORITY=20
	UVM_VMM_FRESH_MEMORY=1 UVM_VMM_PAGE_CHUNK=1)
SHOW=1 try "direct-boot.sh's defaults" "$p" "$fast uvm_press=1" "${all[@]}"
several "plain, 4 processors" "$p" "" SMP=4
several "plain, 1 processor" "$p" "" SMP=1
several "direct-boot.sh's defaults, 4 processors" "$p" "$fast" SMP=4 "${all[@]}"
several "direct-boot.sh's defaults and -x2apic, 4 processors" "$p" "$fast -x2apic" SMP=4 "${all[@]}"
several "direct-boot.sh's defaults, 1 processor" "$p" "$fast" SMP=1 "${all[@]}"
exit $failed
