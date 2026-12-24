#!/bin/bash
# Starts a kernel in QEMU and prints its serial output, with names for the addresses of a panic.
# Usage: try.sh WORKDIR [QEMU options]
# Env: INIT (a static program that becomes process 1, see ../init), ARGS (boot arguments), SECS (time limit), STOP (regular expression that ends the run), SMP, MEM (MB), CPU,
#      ACCEL (kvm or tcg; default: kvm when /dev/kvm is there), LOG (default WORKDIR/serial.log), RAW=1 (the plain
#      kernel instead of a collection)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(cd "$1" && pwd -P)
shift
SECS=${SECS:-30} STOP=${STOP:-Waiting on <dict|UVM-INIT done} LOG=${LOG:-$work/serial.log}
ACCEL=${ACCEL:-$([ -w /dev/kvm ] && echo kvm || echo tcg)}
if [ -z "${CPU:-}" ]; then
	CPU=Penryn,vendor=GenuineIntel,+ssse3,+sse4.1,+sse4.2,+popcnt,+rdrand,+xsave
	[ "$ACCEL" = tcg ] || CPU+=,+invtsc,vmware-cpuid-freq=on
fi
image=$work/kernel
[ "${RAW:-0}" = 1 ] || { image=$work/open.kc; "$here/mkcollection.py" "$work/kernel" "$image"; }
ARGS=${ARGS:-serial=3 debug=0x8 startup_debug=1}
if [ -n "${INIT:-}" ]; then
	ARGS+=" rd=md0"
fi
"$here/mkboot.py" "$image" "$work/open.elf" --args "$ARGS" ${INIT:+--ramdisk "$INIT"} >&2
rm -f "$LOG"
start=$(date +%s.%N)
qemu-system-x86_64 -machine q35 -accel "$ACCEL" -cpu "$CPU" -m "${MEM:-2048}" -smp "${SMP:-1}" -kernel "$work/open.elf" \
	-display none -serial "file:$LOG" -no-reboot "$@" &
qemu=$!
result="time limit"
for ((i = 0; i < SECS * 10; i++)); do
	sleep 0.1
	if grep -qaE "$STOP" "$LOG" 2>/dev/null; then result=reached; break; fi
	{ kill -0 $qemu 2>/dev/null && ! grep -qa 'panic.apple.com' "$LOG"; } 2>/dev/null || { result="QEMU ended"; break; }
done
grep -qa 'Debugger called: <panic>' "$LOG" && result=panic
took=$(echo "$(date +%s.%N) - $start" | bc)
kill $qemu 2>/dev/null || true
wait $qemu 2>/dev/null || true
shown=$(tr -d '\r' <"$LOG" | sed '/^kernel_startup_initialize_upto/d')
[ "${LINES_SHOWN:-60}" = 0 ] || printf '%s\n' "$shown" | tail -n "${LINES_SHOWN:-60}"
if [ "$result" = panic ]; then
	echo "== the panic's addresses"
	grep -aoE '^0xf[0-9a-f]+ : 0xf[0-9a-f]+' "$LOG" | cut -d: -f2 | head -24 |
		xargs "${SYMBOLIZER:-llvm-symbolizer-18}" -p -s --obj="$work/kernel.dSYM/Contents/Resources/DWARF/kernel" | grep .
fi
printf '== %s after %.1f s, %s, %s processors, %s MB\n' "$result" "$took" "$ACCEL" "${SMP:-1}" "${MEM:-2048}"
[ "$result" = reached ]
