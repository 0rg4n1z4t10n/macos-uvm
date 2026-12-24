#!/bin/bash
# Runs the test kernel in plain QEMU: qemu.sh KERNEL [CPUS] [ARGUMENTS] [QEMU OPTIONS...]
set -euo pipefail
kernel=$1 cpus=${2:-1} arguments=${3:-}
shift $(($# < 3 ? $# : 3))
exec timeout --foreground "${UVM_TEST_TIMEOUT:-90}" qemu-system-x86_64 \
	-accel "${UVM_QEMU_ACCEL:-tcg}" -cpu max -machine q35,hpet=on -smp "$cpus" -m 512 \
	-nodefaults -no-user-config -display none -no-reboot -serial stdio \
	-device virtio-rng-pci,addr=5 -kernel "$kernel" -append "$arguments" "$@" < /dev/null
