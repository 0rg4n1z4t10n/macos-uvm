#!/bin/bash
# Usage: qemu.sh BOOTFILE [QEMU options]    Env: SMP, MEM (MB), CPU, ACCEL (kvm or tcg; default: kvm when /dev/kvm is there)
set -euo pipefail
boot=$1
shift
ACCEL=${ACCEL:-$([ -w /dev/kvm ] && echo kvm || echo tcg)}
if [ -z "${CPU:-}" ]; then
	CPU=Penryn,vendor=GenuineIntel,+ssse3,+sse4.1,+sse4.2,+popcnt,+rdrand,+xsave
	[ "$ACCEL" = tcg ] || CPU+=,+invtsc,vmware-cpuid-freq=on
fi
exec qemu-system-x86_64 -machine q35 -accel "$ACCEL" -cpu "$CPU" -m "${MEM:-2048}" -smp "${SMP:-1}" -kernel "$boot" -display none -no-reboot "$@"
