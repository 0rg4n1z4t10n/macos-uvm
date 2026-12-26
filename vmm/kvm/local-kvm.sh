#!/bin/bash
# Runs a command where /dev/kvm exists: a Linux VM with kvm_amd inside QEMU TCG,
# which emulates AMD SVM. The VM sees this machine's whole file system (9p), so
# paths, libraries and the current folder are the same inside. KVM uses shadow
# paging: with npt=1 under QEMU 8.2 a real-mode guest never leaves KVM_RUN.
#
#   local-kvm.sh [-c cpus] [-m megabytes] [-t seconds] [-v] command [args...]
#
# Output is live, stdin is not connected, the exit status is the command's
# (124: timed out, 125: the VM broke). -v also shows the VM kernel's log.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cpus=2 mem=3072 limit=300 verbose=
while getopts 'c:m:t:v' opt; do
	case $opt in
	c) cpus=$OPTARG ;;
	m) mem=$OPTARG ;;
	t) limit=$OPTARG ;;
	v) verbose=1 ;;
	*) exit 125 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -gt 0 ] || { sed -n '2,11s/^# \{0,1\}//p' "$0" >&2; exit 125; }

root=$("$here/fetch-kernel.sh")
version=$(basename "$root"/lib/modules/*)
initrd=$root/../local-kvm-$(sha256sum "$0" | cut -c1-12).cpio.gz

build_initrd() {
	local tree=$1 ko name
	mkdir -p "$tree"/{bin,mod,proc,sys,dev,root}
	cp "$(command -v busybox)" "$tree/bin/busybox"
	for mod in kvm-amd 9pnet_virtio 9p; do
		modprobe -d "$root" -S "$version" --show-depends "$mod"
	done | awk '$1 == "insmod" && !seen[$2]++ { print $2 }' |
	while read -r ko; do
		name=$(basename "$ko" .zst)
		zstd -q -d -f "$ko" -o "$tree/mod/$name"
		echo "$name" >> "$tree/mod/order"
	done
	cat > "$tree/init" <<'INIT'
#!/bin/busybox sh
b=/bin/busybox
$b mount -t proc proc /proc
$b mount -t sysfs sys /sys
$b mount -t devtmpfs dev /dev
$b mkdir -p /dev/pts /dev/shm
$b mount -t devpts devpts /dev/pts
$b mount -t tmpfs shm /dev/shm
$b ln -s /proc/self/fd /dev/fd
while read -r ko; do $b insmod /mod/$ko $($b test $ko != kvm-amd.ko || echo npt=0) || echo "insmod $ko failed"; done < /mod/order
$b chmod 666 /dev/kvm
$b ip link set lo up
for word in $($b cat /proc/cmdline); do
	case $word in uvm.run=*) run=${word#uvm.run=} ;; esac
done
$b mount -t 9p -o trans=virtio,version=9p2000.L,msize=512000,cache=mmap,access=any host /root || $b poweroff -f
for d in proc sys dev; do $b mount --rbind /$d /root/$d; done
$b chroot /root /bin/bash "$run/command" < /dev/null > /dev/hvc0 2>&1
echo $? > /root$run/status
$b sync
$b poweroff -f
INIT
	chmod +x "$tree/init"
}

run=$(mktemp -d /var/tmp/local-kvm.XXXXXX)
trap 'rm -rf "$run"' EXIT

if [ ! -f "$initrd" ]; then
	build_initrd "$run/tree"
	(cd "$run/tree" && find . | cpio -o -H newc --quiet | gzip -1) > "$run/initrd"
	mv "$run/initrd" "$initrd"
	rm -rf "$run/tree"
fi

{
	printf 'export PATH=%q HOME=%q TERM=dumb\n' "$PATH" "$HOME"
	printf 'cd %q\n' "$PWD"
	printf '%q ' "$@"
	echo
} > "$run/command"

touch "$run/console"
[ -z "$verbose" ] || tail -f --pid=$$ "$run/console" >&2 &
status=0
timeout --foreground "$limit" qemu-system-x86_64 \
	-accel tcg,thread=multi -cpu max,la57=off -smp "$cpus" -m "$mem" \
	-nodefaults -no-user-config -display none -no-reboot \
	-kernel "$root/boot/vmlinuz-$version" -initrd "$initrd" \
	-append "console=ttyS0 $([ -n "$verbose" ] && echo loglevel=7 || echo quiet) panic=-1 mitigations=off uvm.run=$run" \
	-serial "file:$run/console" \
	-device virtio-serial-pci -chardev stdio,id=out,signal=off -device virtconsole,chardev=out \
	-fsdev local,id=host,path=/,security_model=passthrough,multidevs=remap \
	-device virtio-9p-pci,fsdev=host,mount_tag=host < /dev/null || status=$?

[ "$status" -ne 124 ] || { echo "local-kvm: timed out after $limit s" >&2; exit 124; }
if [ ! -s "$run/status" ]; then
	echo "local-kvm: the VM stopped before the command ended (qemu status $status)" >&2
	[ -n "$verbose" ] || tail -40 "$run/console" >&2
	exit 125
fi
exit "$(cat "$run/status")"
