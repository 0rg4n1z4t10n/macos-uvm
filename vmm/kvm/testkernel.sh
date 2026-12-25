#!/bin/bash
# Starts the test kernel, once or many times, and judges its output.
#
#   testkernel.sh [-b qemu|uvm] [-c cpus] [-m megabytes] [-n starts] [-j jobs]
#                 [-t seconds] [-a 'kernel arguments'] [-o folder] [-d]
#
# -d starts it the way uvm-vmm starts macOS without firmware (-f kcboot), with a
# disk in memory, and has it check what it was handed.
# One start prints the kernel's output; several print a line per failed start,
# whose output stays in the folder. UVM_VMM and UVM_VMM_OPTIONS choose the VMM
# binary and add options to it, UVM_QEMU_ACCEL and UVM_QEMU_OPTIONS do for QEMU.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
backend=qemu cpus=1 mem=512 starts=1 jobs=1 limit=90 arguments= out= direct=
while getopts 'b:c:m:n:j:t:a:o:d' opt; do
	case $opt in
	b) backend=$OPTARG ;;
	c) cpus=$OPTARG ;;
	m) mem=$OPTARG ;;
	n) starts=$OPTARG ;;
	j) jobs=$OPTARG ;;
	t) limit=$OPTARG ;;
	a) arguments=$OPTARG ;;
	o) out=$OPTARG ;;
	d) direct=1 backend=uvm ;;
	*) exit 2 ;;
	esac
done
[ -n "$out" ] || out=$(mktemp -d "${TMPDIR:-/tmp}/testkernel.XXXXXX")
mkdir -p "$out/build"
out=$(cd "$out" && pwd)
make -s -C "$here/testkernel" OUT="$out/build" >&2
kernel=$out/build/testkernel
if [ -n "$direct" ]; then
	disk_size=1234567
	export UVM_VMM_SYSTEM_ID=00112233445566778899aabbccddeeff UVM_VMM_RAMDISK=$out/build/ramdisk
	(yes uvm || true) | head -c $disk_size > "$UVM_VMM_RAMDISK"
fi
vmm=${UVM_VMM:-$here/../hv/build/uvm-vmm-core}

command() {
	case $backend in
	qemu)
		run=(qemu-system-x86_64 -accel "${UVM_QEMU_ACCEL:-tcg}" -cpu max -machine q35,hpet=on
			-smp "$cpus" -m "$mem" -nodefaults -no-user-config -display none -no-reboot
			-serial stdio -device virtio-rng-pci,addr=5
			${UVM_QEMU_OPTIONS:-} -kernel "$kernel" -append "$arguments")
		;;
	uvm)
		truncate -s 1M "$1.disk"
		run=("$vmm" -A -c "$cpus" -m "${mem}M" -s 0:0,hostbridge -s 31,lpc -l com1,stdio
			-s 4,ahci-hd,"$1.disk" -s 5,virtio-rnd ${UVM_VMM_OPTIONS:-}
			-f "multiboot,$kernel,,kvm $arguments")
		if [ -n "$direct" ]; then
			local uuid=5a6b7c8d-0123-4567-89ab-cdef01234567
			run[-1]="kcboot,$kernel.kc,$uuid,kvm uuid=$uuid system-id=$UVM_VMM_SYSTEM_ID"
			run[-1]+=" ramdisk=$disk_size megabytes=$mem $arguments"
		fi
		;;
	*) echo "unknown backend $backend" >&2; exit 2 ;;
	esac
}

judge() {
	local file=$1 status=$2
	if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then
		echo "timed out after $limit s, last line: $(tail -1 "$file")"
	elif grep -q '^ring3 ' "$file" && ! grep -q '^[a-zA-Z]* ring3-instructions ' "$file"; then
		echo "the VM ended at the ring-3 instruction $(grep -o '^ring3 [a-z0-9]*' "$file" | tail -1 | cut -d' ' -f2), VMM status $status"
	elif [ "$status" -ge 128 ]; then
		echo "the VMM died from signal $((status - 128)), last line: $(tail -1 "$file")"
	elif grep -q '^FAIL' "$file"; then
		grep '^FAIL' "$file" | head -5 | paste -sd ';'
	elif ! grep -q '^DONE pass=[1-9][0-9]* fail=0 ' "$file"; then
		echo "no DONE line, VMM status $status, last line: $(tail -1 "$file")"
	else
		return 0
	fi
	return 1
}

start() {
	local file=$out/$1.txt status=0 why began=$EPOCHREALTIME
	command "$out/$1"
	if [ "$starts" -eq 1 ]; then
		timeout -k 5 "$limit" "${run[@]}" < /dev/null 2>&1 | tee "$file" || status=${PIPESTATUS[0]}
	else
		timeout -k 5 "$limit" "${run[@]}" < /dev/null > "$file" 2>&1 || status=$?
	fi
	rm -f "$out/$1.disk"
	if why=$(judge "$file" "$status"); then
		[ "$starts" -eq 1 ] || rm "$file"
		echo "$(((${EPOCHREALTIME/./} - ${began/./}) / 1000))" >> "$out/times"
	else
		echo "start $1 failed: $why ($file)" | tee -a "$out/failed"
	fi
}

rm -f "$out/times" "$out/failed"
for ((i = 1; i <= starts; i++)); do
	while [ "$(jobs -rp | wc -l)" -ge "$jobs" ]; do wait -n || true; done
	if [ "$starts" -eq 1 ]; then start "$i"; else start "$i" & fi
done
wait
failed=0
[ ! -f "$out/failed" ] || failed=$(wc -l < "$out/failed")
echo "$backend, $cpus CPUs: $((starts - failed)) of $starts starts good$(
	[ ! -f "$out/times" ] || sort -n "$out/times" | awk '{ t[NR] = $1 } END { printf ", ms: fastest %d, median %d, slowest %d", t[1], t[int((NR + 1) / 2)], t[NR] }')"
[ "$failed" -eq 0 ]
