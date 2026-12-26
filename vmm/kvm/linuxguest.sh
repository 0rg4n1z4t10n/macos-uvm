#!/bin/bash
# Boots Ubuntu's kernel with an initramfs of our checks and judges the result.
#
#   linuxguest.sh [-b qemu|uvm] [-c cpus] [-m megabytes] [-t seconds] [-n tap]
#                 [-a 'checks'] [-k 'kernel arguments'] [-o folder]
#
# -a names the checks to run (comma separated; all by default). -n gives uvm a
# tap interface, made with sudo if it does not exist (10.0.77.1/24). The kernel
# comes from fetch-kernel.sh; the initramfs lives in the output folder.
# UVM_LESS=N divides the data that the host sends in its checks by N, for a slow machine, and
# -k uvm.patience=SECONDS lets the guest wait longer for the host's side of a check (60 by default).
# UVM_AGENT is a static vmm/guest/build/agent-linux (built here if not set).
# UVM_VMM, UVM_VMM_OPTIONS, UVM_QEMU_ACCEL and UVM_QEMU_OPTIONS as in testkernel.sh.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
backend=qemu cpus=2 mem=1024 limit=240 tap= only= extra= out=
while getopts 'b:c:m:t:n:a:k:o:' opt; do
	case $opt in
	b) backend=$OPTARG ;;
	c) cpus=$OPTARG ;;
	m) mem=$OPTARG ;;
	t) limit=$OPTARG ;;
	n) tap=$OPTARG ;;
	a) only=$OPTARG ;;
	k) extra=$OPTARG ;;
	o) out=$OPTARG ;;
	*) exit 2 ;;
	esac
done
[ -n "$out" ] || out=$(mktemp -d "${TMPDIR:-/tmp}/linuxguest.XXXXXX")
mkdir -p "$out"
out=$(cd "$out" && pwd)
log=$out/output.txt
tool=$out/tool
vmm=${UVM_VMM:-$here/../hv/build/uvm-vmm-core}
# Unix socket paths are short, output folders may not be.
sockets=$(mktemp -d /tmp/uvm-lg.XXXXXX)
pids=()
cleanup() {
	exec 3>&- || true
	[ ${#pids[@]} -eq 0 ] || kill "${pids[@]}" 2> /dev/null || true
	rm -rf "$sockets" "$out/tree" "$out/blk" "$out/blk.writes" "$out/ahci" "$out/initrd" "$out/agent" "$out/share" "$out/marked" "$tool"
}
trap cleanup EXIT

root=$("$here/fetch-kernel.sh")
version=$(basename "$root"/lib/modules/*)
kernel=$root/boot/vmlinuz-$version

"${CC:-cc}" -O2 -static -o "$tool" "$here/linuxguest/tool.c"
rm -rf "$out/tree"
mkdir -p "$out/tree"/{bin,mod,proc,sys,dev,tmp}
cp "$(command -v busybox)" "$tool" "$out/tree/bin/"
if [ -z "${UVM_AGENT:-}" ]; then
	mkdir -p "$out/agent"
	cp "$here"/../guest/{Makefile,*.c,*.h} "$out/agent/"
	CFLAGS="-Os -static" make -s -C "$out/agent" build/agent-linux > "$out/agent.log" 2>&1 || { cat "$out/agent.log"; exit 1; }
	UVM_AGENT=$out/agent/build/agent-linux
fi
cp "$UVM_AGENT" "$out/tree/bin/agent"
cp "$here/linuxguest/init" "$here/linuxguest/lib.sh" "$out/tree/"
chmod +x "$out/tree/init"
for mod in virtio_pci virtio_blk virtio_net virtio_console sd_mod ahci virtio-rng virtiofs vmw_vsock_virtio_transport vsock_loopback; do
	modprobe -d "$root" -S "$version" --show-depends "$mod"
done | awk '$1 == "insmod" && !seen[$2]++ { print $2 }' | while read -r ko; do
	name=$(basename "$ko" .zst)
	zstd -q -d -f "$ko" -o "$out/tree/mod/$name"
	echo "$name" >> "$out/tree/mod/order"
done
(cd "$out/tree" && find . | cpio -o -H newc --quiet | gzip -1) > "$out/initrd"

declare -A sums before
for disk in blk ahci; do
	head -c 32M /dev/urandom > "$out/$disk"
	sums[$disk]=$(sha256sum < "$out/$disk" | cut -c1-64)
	truncate -s 96M "$out/$disk"
	before[$disk]=$(sha256sum < "$out/$disk")
done
# On the way out of the shared folder there is something to find.
mkdir -p "$out/share/from-host/sub" "$out/marked"
echo host > "$out/marked/marker"
ln -sfn "$out/marked" "$out/share/etc-link"
for i in $(seq 40); do head -c $((i * i * 97)) /dev/urandom > "$out/share/from-host/$i"; done
cp "$out/share/from-host/40" "$out/share/from-host/sub/a name with spaces"
tree_sum() { (cd "$1" && find . -type f -exec sha256sum {} + | LC_ALL=C sort | sha256sum | cut -c1-64); }
input_size=3000
input=$(head -c 3000 /dev/urandom | base64 -w0 | head -c $input_size)
port=$((20000 + $$ % 20000))

arguments="console=ttyS0,115200 panic=-1 $extra uvm.cpus=$cpus uvm.only=$only uvm.blk=${sums[blk]} uvm.ahci=${sums[ahci]} uvm.hvc=1 uvm.serial=$input_size"
case $backend in
qemu)
	arguments+=" uvm.net=$port uvm.gateway=10.0.2.2"
	vmm_command() {
		run=(qemu-system-x86_64 -accel "${UVM_QEMU_ACCEL:-tcg}" -cpu max -machine q35,hpet=on
			-smp "$cpus" -m "$mem" -nodefaults -no-user-config -display none -no-reboot
			-chardev stdio,id=com1,signal=off -serial chardev:com1
			-drive "file=$out/blk,format=raw,if=none,id=blk" -device virtio-blk-pci,drive=blk
			-drive "file=$out/ahci,format=raw,if=none,id=ahci" -device ide-hd,drive=ahci
			-netdev user,id=net -device virtio-net-pci,netdev=net -device virtio-rng-pci
			-chardev "socket,id=hvc,path=$sockets/hvc,server=on,wait=off"
			-device virtio-serial-pci -device virtconsole,chardev=hvc
			${UVM_QEMU_OPTIONS:-} -kernel "$kernel" -initrd "$out/initrd" -append "$1")
	}
	reboot_status=0
	;;
uvm)
	arguments+=" uvm.vsock=1026 uvm.ports=1 uvm.share=$(tree_sum "$out/share/from-host")"
	network=()
	if [ "$tap" = user ]; then
		# gvproxy as uvm-start runs it for NET=user (vmm/net): no root, no way to the host
		[ -x "${UVM_GVPROXY:-}" ] || { echo "-n user needs UVM_GVPROXY, built by vmm/net/gvproxy/build.sh" >&2; exit 2; }
		(umask 077; head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$sockets/net.token")
		printf 'stack:\n  nat:\n    192.168.127.254: 192.0.2.1\napi-token-file: %s\n' "$sockets/net.token" > "$sockets/net.yaml"
		"$UVM_GVPROXY" -config "$sockets/net.yaml" -listen-vfkit "unixgram://$sockets/net.sock" > "$out/gvproxy.log" 2>&1 &
		pids+=($!)
		for _ in $(seq 50); do [ -S "$sockets/net.sock" ] && break; sleep 0.1; done
		hostip=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("192.0.2.1", 1)); print(s.getsockname()[0])')
		refport=$((port + 1))
		: > "$out/refused"
		python3 - "$refport" "$out/refused" <<'PY' &
import socket, sys, threading
port, out = int(sys.argv[1]), sys.argv[2]
def tcp():
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", port)); s.listen(8)
    while True:
        c, a = s.accept(); open(out, "a").write("tcp from %s to %s\n" % (a[0], c.getsockname()[0])); c.close()
def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", port))
    while True:
        d, a = s.recvfrom(100); open(out, "a").write("udp from %s\n" % a[0])
threading.Thread(target=tcp, daemon=True).start(); udp()
PY
		pids+=($!)
		network=(-s "6,virtio-tap,unixgram=$sockets/net.sock")
		arguments+=" uvm.usernet=1 uvm.hostip=$hostip uvm.refport=$refport uvm.echoport=$port uvm.netlocal=${UVM_NET_LOCAL:-0}"
	elif [ -n "$tap" ]; then
		if ! ip link show "$tap" > /dev/null 2>&1; then
			as_root=()
			[ "$(id -u)" -eq 0 ] || as_root=(sudo)
			"${as_root[@]}" ip tuntap add "$tap" mode tap user "$(id -un)"
			"${as_root[@]}" ip addr add 10.0.77.1/24 dev "$tap"
			"${as_root[@]}" ip link set "$tap" up
		fi
		network=(-s "6,virtio-tap,$tap")
		arguments+=" uvm.net=$port uvm.gateway=10.0.77.1 uvm.address=10.0.77.2"
	fi
	vmm_command() {
		run=("$vmm" -A -c "$cpus" -m "${mem}M" -s 0:0,hostbridge -s 31,lpc -l com1,stdio
			-s "2,virtio-blk,$out/blk,writes=$out/blk.writes" -s "4,ahci-hd,$out/ahci" -s 5,virtio-rnd "${network[@]}"
			-s "7,virtio-sock,guest_cid=3,path=$sockets" -s "8,virtio-console,hvc=$sockets/hvc"
			-s "9,virtio-fs,tag=share,path=$out/share" -s "10,virtio-fs,ro,tag=look,path=$out/share"
			-p 127.0.0.1:0:80 -p 0:81/tcp -p 127.0.0.1:0:82
			${UVM_VMM_OPTIONS:-} -f "kexec,$kernel,$out/initrd,$1")
	}
	reboot_status=2
	;;
*) echo "unknown backend $backend" >&2; exit 2 ;;
esac

mkfifo "$sockets/stdin"
exec 3<> "$sockets/stdin"
: > "$log"

wait_for() {
	until grep -q "^$1" "$log"; do sleep 0.1; done
}

"$tool" serve "tcp:0.0.0.0:$port" &
pids+=($!)
"$tool" serve "unix:$sockets/00000002.00000402" &
pids+=($!)
(
	until [ -S "$sockets/hvc" ]; do sleep 0.05; done
	exec "$tool" reflect "unix:$sockets/hvc"
) &
pids+=($!)
from_host() { # check command...: runs once the guest is ready for it, and tells the guest how it went
	local note name=$1
	shift
	wait_for "ready $name"
	if note=$("$@" 2>&1); then note="ok $note"; else note="failed: $note"; fi
	echo "$note" | paste -sd ' ' | tee "$out/host-$name.txt" >&3
}
into_guest="unix:$sockets/connect!00000003.00000401"
less=${UVM_LESS:-1}
in_turn() {
	"$tool" echo "$into_guest" $((8000000 / less)) 4 && "$tool" echo "$into_guest" 1000 40 &&
		"$tool" trips "$into_guest" $((1000 / less)) && "$tool" calls "$into_guest" $((300 / less))
}
at_once() {
	"$tool" calls "$into_guest" $((300 / less)) &
	local calls=$!
	"$tool" echo "$into_guest" $((8000000 / less)) 16 && wait $calls
}
from_host vsock-from-host in_turn &
pids+=($!)
from_host vsock-load at_once &
pids+=($!)
published() { # guest's port
	grep -a -m1 "^uvm-vmm: port .* -> $1" "$log" | sed 's/.* port \([^ ]*\) .*/tcp:\1/' | tr -d '\r'
}
if [ "$backend" = uvm ]; then
	# Made before the guest runs, so it waits for the agent.
	(
		wait_for "uvm-vmm: port .* -> 82"
		"$tool" trips "$(published 80)" 1 > "$sockets/early" 2>&1 || echo failed >> "$sockets/early"
		from_host ports-early eval 'cat "$sockets/early"; ! grep -q failed "$sockets/early"'
	) &
	pids+=($!)
	(
		wait_for "uvm-vmm: port .* -> 82"
		into_guest=$(published 80)
		from_host ports eval '"$tool" refused "$(published 82)" && "$tool" trips "$(published 81)" 10 && in_turn'
		from_host ports-load at_once
	) &
	pids+=($!)
	from_host share-changed eval 'echo "from the host" > "$out/share/changed.new" && mv "$out/share/changed.new" "$out/share/changed"' &
	pids+=($!)
fi
(
	wait_for "ready serial-input"
	sleep 0.3
	printf %s "$input" >&3
) &
pids+=($!)

failures=()
status=0
vmm_command "$arguments"
timeout --foreground -s QUIT -k 10 "$limit" "${run[@]}" < "$sockets/stdin" 2>&1 | tee "$log" || status=${PIPESTATUS[0]}
sed -i 's/\r//g' "$log"
[ "$status" -lt 124 ] || failures+=("the VMM ended with status $status (124: over $limit s)")
grep -q '^DONE pass=[1-9][0-9]* fail=0 ' "$log" || failures+=("no DONE line without failures")
while read -r line; do failures+=("$line"); done < <(grep '^FAIL' "$log" | cut -c1-300)

while read -r _ disk sum; do
	file=$([ "$disk" = vda ] && echo blk || echo ahci)
	if [ -f "$out/$file.writes" ]; then
		[ "$(sha256sum < "$out/$file")" = "${before[$file]}" ] || failures+=("$file: the image has changed, though writes go to another file")
		file+=.writes
	fi
	on_disk=$(dd if="$out/$file" bs=1M skip=32 count=16 2> /dev/null | sha256sum | cut -c1-64)
	[ "$on_disk" = "$sum" ] || failures+=("$file: the image does not hold what the guest wrote")
done < <(grep -o 'checksum [vs]da [0-9a-f]*' "$log")
if grep -q '^share-sum' "$log"; then
	[ "$(grep '^share-sum' "$log" | cut -d' ' -f2)" = "$(tree_sum "$out/share/from-guest")" ] || failures+=("the shared folder does not hold what the guest wrote")
fi
if grep -q '^serial-end' "$log"; then
	sent=$(grep '^serial-end' "$log" | cut -d' ' -f2)
	got=$(sed -n '/^serial-begin$/,/^serial-end/p' "$log" | sed '1d;$d' | sha256sum | cut -c1-64)
	[ "$sent" = "$got" ] || failures+=("serial output differs from what the guest wrote")
fi
if grep -q '^ok serial-input' "$log"; then
	sent=$(printf %s "$input" | sha256sum | cut -c1-64)
	grep '^ok serial-input' "$log" | grep -q "$sent" || failures+=("serial input arrived changed")
fi

if [ "$tap" = user ] && [ -s "$out/refused" ]; then
	failures+=("through gvproxy the VM reached the host: $(tr '\n' ';' < "$out/refused")")
fi

if [ -z "$only" ] && [ ${#failures[@]} -eq 0 ]; then
	status=0
	vmm_command "$arguments uvm.mode=reboot"
	timeout --foreground -s QUIT -k 10 "$limit" "${run[@]}" < /dev/null > "$out/reboot.txt" 2>&1 || status=$?
	if grep -q '^DONE' "$out/reboot.txt" && [ "$status" -eq "$reboot_status" ]; then
		echo "ok reboot VMM status $status"
	else
		failures+=("reboot: VMM status $status, expected $reboot_status, last line: $(tail -1 "$out/reboot.txt")")
	fi
fi

for f in "${failures[@]+"${failures[@]}"}"; do echo "problem: $f"; done
echo "$backend, Linux $version, $cpus CPUs: $([ ${#failures[@]} -eq 0 ] && echo good || echo "${#failures[@]} problems") ($log)"
[ ${#failures[@]} -eq 0 ]
