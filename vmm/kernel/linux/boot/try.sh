#!/bin/bash
# Starts a kernel in QEMU and prints its serial output, with names for the addresses of a panic.
# Usage: try.sh WORKDIR [QEMU options]
# Env: FRESH=1 (mkboot.py's --fresh-memory), INIT (a static program that becomes process 1, see ../init), ARGS (boot arguments), SECS (time limit),
#      STOP (regular expression that ends the run), LOG (default WORKDIR/serial.log; LOG.times has each line's time), RAW=1 (the plain kernel instead
#      of a collection), and qemu.sh's
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(cd "$1" && pwd -P)
shift
SECS=${SECS:-30} STOP=${STOP:-Waiting on <dict|UVM-INIT done} LOG=${LOG:-$work/serial.log}
export ACCEL=${ACCEL:-$([ -w /dev/kvm ] && echo kvm || echo tcg)}
image=$work/kernel
[ "${RAW:-0}" = 1 ] || { image=$work/open.kc; "$here/mkcollection.py" "$work/kernel" "$image"; }
ARGS=${ARGS:-serial=3 debug=0x8 startup_debug=1}
if [ -n "${INIT:-}" ]; then
	ARGS+=" rd=md0"
fi
"$here/mkboot.py" "$image" "$work/open.elf" --args "$ARGS" ${INIT:+--ramdisk "$INIT"} ${FRESH:+--fresh-memory} >&2
rm -f "$LOG"
start=$(date +%s.%N)
"$here/qemu.sh" "$work/open.elf" -serial stdio "$@" </dev/null > >(tee "$LOG" | perl -MTime::HiRes=time -ne 'BEGIN { $| = 1; $s = time } printf "%.3f %s", time - $s, $_' > "$LOG.times") &
qemu=$!
result="time limit" seen=
for ((i = 0; i < SECS * 10; i++)); do
	sleep 0.1
	[ -z "$seen" ] && grep -qa 'UVM-INIT child ended' "$LOG" 2>/dev/null && seen=$(echo "$(date +%s.%N) - $start" | bc)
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
printf '== %s after %.1f s%s, %s, %s processors, %s MB\n' "$result" "$took" "${seen:+, child ended after ${seen:0:4} s}" "$ACCEL" "${SMP:-1}" "${MEM:-2048}"
echo "== $(wc -c < "$LOG") characters; longest waits before a line:"
tr -d '\r' < "$LOG.times" | perl -ne '/^([0-9.]+) (.*)/ or next; printf "%6.0f ms, at %.2f s: %s\n", 1000 * ($1 - $l), $1, substr($2, 0, 90); $l = $1' | sort -rn | awk -v n="${WAITS:-5}" 'NR <= n'
[ "$result" = reached ]
