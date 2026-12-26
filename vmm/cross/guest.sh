#!/bin/bash
# Starts a Linux guest whose process 1 is bench.c and prints its lines.
# Usage: guest.sh amd64|arm64 BENCH KERNEL ACCEL [CPU]    Env: SMP, MEM, SECS, QEMU_ARGS
set -euo pipefail
arch=$1 bench=$2 kernel=$3 accel=$4 cpu=${5:-max}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/root/dev" "$work/root/proc"
cp "$bench" "$work/root/init"
(cd "$work/root" && find . | cpio -o -H newc --quiet) > "$work/initrd"
case $arch in
amd64) run=(qemu-system-x86_64 -machine q35) console=ttyS0 ;;
arm64) run=(qemu-system-aarch64 -machine virt,gic-version=3) console=ttyAMA0 ;;
esac
start=$(date +%s.%N)
timeout "${SECS:-300}" "${run[@]}" -accel "$accel" -cpu "$cpu" -m "${MEM:-1024}" -smp "${SMP:-2}" -kernel "$kernel" -initrd "$work/initrd" \
	-append "console=$console quiet loglevel=1 panic=-1 mitigations=off" -display none -serial stdio -monitor none -no-reboot ${QEMU_ARGS:-} \
	< /dev/null > "$work/log" 2>&1 || true
tr -d '\r' < "$work/log" | grep '^BENCH' | grep -v '^BENCH end' || { tail -20 "$work/log" >&2; exit 1; }
tr -d '\r' < "$work/log" | grep -q '^BENCH end' || { echo "The guest ended early" >&2; tail -5 "$work/log" >&2; exit 1; }
printf 'BENCH whole run = %.1f s\n' "$(echo "$(date +%s.%N) - $start" | bc)"
