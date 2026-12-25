#!/bin/bash
# Starts an older kernel in our VMM with KVM: up to 10.15 the plain file and one with drivers inside, as Apple packs them, from 11 on a collection;
# without and with each of the VMM's changes to the kernel. Usage: VMM=uvm-vmm-core test.sh WORKDIR MODEL [ROUNDS]
# WORKDIR holds kernel and init. MODEL is UVM_VMM_CPU_MODEL (306a9 for an Ivy Bridge); an empty one shows a Penryn.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) work=$(cd "$1" && pwd -P) rounds=${3:-10} failed=0
[ -z "$2" ] || export UVM_VMM_CPU_MODEL=$2
# Up to 10.14 serial=3 alone prints nothing: debug=8 opens the port.
export UVM_VMM_STACK=1 MEM=${MEM:-4096} SECS=30
if grep -qaE "Darwin Kernel Version 1[0-9]\." "$work/kernel"; then
	export RAW=1
	p=$work/packed folders="$work $work/packed"
	mkdir -p "$p"
	others=$(for i in $(seq 60); do echo "<dict><key>CFBundleIdentifier</key><string>org.uvm.usb$i</string><key>CFBundleVersion</key><string>1.0</string><key>_PrelinkBundlePath</key><string>/System/Library/Extensions/usb$i.kext</string><key>IOKitPersonalities</key><dict><key>usb</key><dict><key>CFBundleIdentifier</key><string>org.uvm.usb$i</string><key>IOClass</key><string>UVMAbsent$i</string><key>IOProviderClass</key><string>IOUSBDevice</string></dict></dict></dict>"; done)
	"$here/../boot/mkprelink.py" "$work/kernel" "$p/kernel" <(echo "$others")
	printf '%s\n' org.uvm.moved com.apple.kpi.{bsd,iokit,libkern,mach} > "$work/kept.txt"
else
	export RAW=0
	p=$work folders=$work
	echo org.uvm.none > "$work/kept.txt"
fi

# How fast the processor's clock runs, which the guest reads as it is. The times at which lines arrive don't do: the kernel's text can wait in its buffer.
khz=$(gcc -O1 -x c -o "$work/khz" - <<'C' && "$work/khz"
#include <stdio.h>
#include <time.h>
int main(void)
{
	struct timespec a, b;
	clock_gettime(CLOCK_MONOTONIC, &a);
	unsigned long long from = __builtin_ia32_rdtsc();
	nanosleep(&(struct timespec){0, 200000000}, 0);
	unsigned long long to = __builtin_ia32_rdtsc();
	clock_gettime(CLOCK_MONOTONIC, &b);
	printf("%.0f\n", (to - from) * 1e6 / ((b.tv_sec - a.tv_sec) * 1e9 + b.tv_nsec - a.tv_nsec));
}
C
)
echo "the processor's clock: $khz kHz"

try() {
	local name=$1 folder=$2 args="debug=8 $3" log waits status=0
	shift 3
	log=$(env "$@" "$here/../boot/vmm-try.sh" "$folder" "$work/init" "$args" 2>&1) || status=1
	if [ "$folder" = "$work/packed" ] && ! grep -q "UVM-KEXT [1-5]: runs where it was linked for" <<< "$log"; then status=1; fi
	# Two processors can mix the letters of their lines, so that a mark is missing: 0.
	waits=$(sed -nE 's/^.*UVM-INIT clock: ([0-9]+)$/\1/p' <<< "$log" | awk -v khz="$khz" 'NR == 1 { first = $1 } { last = $1 } END { printf "%d", NR == 4 ? (last - first) / khz : 0 }')
	if [ "$waits" != 0 ] && { [ "$waits" -lt 298 ] || [ "$waits" -gt 600 ]; }; then status=1; fi
	if [ $status = 0 ]; then echo "ok    $name, process 1's three waits of 100 ms took $waits ms"; else echo "FAIL  $name"; failed=1; fi
	{ [ $status = 0 ] && [ -z "${SHOW:-}" ]; } || sed 's/^/      /' <<< "$log"
}
several() {
	local name=$1 n good=0 last= longest=0 took
	shift
	for ((n = 0; n < rounds; n++)); do
		last=$(try "$name" "$@")
		if [[ $last == ok* ]]; then good=$((good + 1)); else failed=1; fi
		[[ $last == ok* ]] || bad=$last
		took=${last% ms*} took=${took##* }
		[[ $last == ok* ]] && [ "$took" -gt $longest ] && longest=$took
	done
	echo "$good of $rounds  $name, the three waits took up to $longest ms"
	[ $good = "$rounds" ] || echo "$bad"
	bad=
}
bad=
for folder in $folders; do
	for smp in 1 4; do SHOW=1 try "${folder##*/}, $smp processors" "$folder" "" SMP=$smp; done
done
try "8 GB, memory used and locked" "$p" "uvm_press=1 uvm_touch=1" MEM=8192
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
several "direct-boot.sh's defaults, 1 processor" "$p" "$fast" SMP=1 "${all[@]}"
exit $failed
