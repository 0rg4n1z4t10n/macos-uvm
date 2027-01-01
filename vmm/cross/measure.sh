#!/bin/bash
# Runs the same jobs natively, translated program by program, and in VMs of both processors: measure.sh PREPARED OUT    Env: ROUNDS
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) in=$(cd "$1" && pwd -P) rounds=${ROUNDS:-3}
mkdir -p "$2" && cd "$2"
host=$(dpkg --print-architecture)
{ grep -m1 'model name' /proc/cpuinfo || lscpu | grep 'Model name'; nproc; uname -r; qemu-system-x86_64 --version | head -1; [ -w /dev/kvm ] && echo KVM || echo no KVM; } | tee host.txt
one() { # name, command
	local name=$1
	shift
	for ((r = 1; r <= rounds; r++)); do timeout 200 "$@" > "$name.$r" 2> "$name.$r.err" || { echo "$name failed:"; tail -5 "$name.$r.err"; }; done
}
one native "$in/bench.$host"
if [ "$host" = amd64 ]; then
	one user-arm64 qemu-aarch64-static -cpu max,pauth-impdef=on "$in/bench.arm64"
	[ ! -w /dev/kvm ] || one vm-amd64-kvm "$here/guest.sh" amd64 "$in/bench.amd64" "$in/kernel.amd64" kvm host
	one vm-arm64-slow-signatures "$here/guest.sh" arm64 "$in/bench.arm64" "$in/kernel.arm64" tcg max,pauth-impdef=off
else
	one user-amd64 qemu-x86_64-static -cpu Nehalem "$in/bench.amd64"
	! command -v box64 > /dev/null || one box64-amd64 env BOX64_LOG=0 BOX64_LD_LIBRARY_PATH=/usr/x86_64-linux-gnu/lib box64 "$in/bench.amd64.dynamic"
	[ ! -w /dev/kvm ] || one vm-arm64-kvm "$here/guest.sh" arm64 "$in/bench.arm64" "$in/kernel.arm64" kvm host
fi
one vm-amd64 "$here/guest.sh" amd64 "$in/bench.amd64" "$in/kernel.amd64" tcg Nehalem
one vm-arm64 "$here/guest.sh" arm64 "$in/bench.arm64" "$in/kernel.arm64" tcg max,pauth-impdef=on
for elf in "$in"/darwin-*.elf; do
	name=$(basename "$elf" .elf)
	"$here/darwin.sh" "${name#darwin-}" "$elf" tcg 5
	[ "$host" != amd64 ] || [ ! -w /dev/kvm ] || "$here/darwin.sh" "${name#darwin-}" "$elf" kvm 5
done | tee darwin.txt
python3 "$here/table.py" . | tee table.md
