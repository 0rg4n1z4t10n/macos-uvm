#!/bin/bash
# Starts a Darwin kernel built from Apple's public source several times and prints how long each start took up to our own process 1.
# Usage: darwin.sh NAME FILE.elf ACCEL STARTS    FILE.elf is from ../kernel/linux/boot/mkboot.py
set -euo pipefail
name=$1 elf=$2 accel=$3 starts=$4
CPU=Penryn,vendor=GenuineIntel,+ssse3,+sse4.1,+sse4.2,+popcnt,+rdrand,+xsave
[ "$accel" != kvm ] || CPU+=,+invtsc,vmware-cpuid-freq=on
log=$(mktemp)
for smp in 1 4; do
	times= good=0
	for ((i = 0; i < starts; i++)); do
		took=$(timeout 60 qemu-system-x86_64 -machine q35 -accel "$accel" -cpu "$CPU" -m 2048 -smp $smp -kernel "$elf" -display none -no-reboot -serial stdio \
			< /dev/null 2>&1 | tee "$log" | perl -MTime::HiRes=time -ne 'BEGIN { $s = time } if (/UVM-INIT hello/ && !$t) { $t = time - $s } END { printf "%.0f", 1000 * $t if $t }' || true)
		if grep -qa 'UVM-INIT done' "$log" && [ -n "$took" ]; then good=$((good + 1)) times+="$took "; fi
	done
	echo "DARWIN $name, $accel, $smp processors: $good of $starts good, ms to process 1: $(echo $times | tr ' ' '\n' | sort -n | tr '\n' ' ')"
	[ $good -gt 0 ] || tail -5 "$log"
done
rm -f "$log"
