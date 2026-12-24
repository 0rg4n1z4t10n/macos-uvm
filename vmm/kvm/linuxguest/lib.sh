cpus() {
	echo "$(nproc) of $cpus online; $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2)"
	echo " tsc flags: $(grep -m1 ^flags /proc/cpuinfo | tr " " "\n" | grep tsc | tr "\n" " ")"
	grep -m1 -E "^cpu family" /proc/cpuinfo
	grep -m1 "power management" /proc/cpuinfo
	[ "$(nproc)" = "$cpus" ]
}

clocksources() {
	dir=/sys/devices/system/clocksource/clocksource0
	first=$(cat $dir/current_clocksource) bad=0 low= high=
	echo "chosen $first;"
	for name in $(cat $dir/available_clocksource); do
		echo "$name" > $dir/current_clocksource
		rate=$(tool tsc)
		echo "$name: TSC at $rate kHz;"
		if [ -z "$low" ] || [ "$rate" -lt "$low" ]; then low=$rate; fi
		if [ -z "$high" ] || [ "$rate" -gt "$high" ]; then high=$rate; fi
	done
	echo "$first" > $dir/current_clocksource
	[ $((high - low)) -lt $((high / 50)) ]
}

cached_out() { sync; echo 3 > /proc/sys/vm/drop_caches; }
part_sum() { # disk skip-MB count-MB dd-options
	dd if=/dev/$1 bs=1M skip=$2 count=$3 $4 2> /dev/null | sha256sum | cut -c1-64
}

# The first 32 MB hold what the host wrote; the next 16 MB are ours to write.
disk() { # disk checksum
	for i in 1 2 3 4 5 6 7 8 9 10; do [ -b /dev/$1 ] && break; sleep 0.5; done
	[ -b /dev/$1 ] || { echo "no /dev/$1"; return 1; }
	start=$(cut -d' ' -f1 /proc/uptime)
	got=$(part_sum $1 0 32)
	[ "$got" = "$2" ] || { echo "read $got, the host wrote $2"; return 1; }
	cached_out
	[ "$(part_sum $1 0 32 iflag=direct)" = "$2" ] || { echo "direct read differs"; return 1; }
	dd if=/dev/urandom of=/tmp/data bs=1M count=16 2> /dev/null
	wrote=$(sha256sum < /tmp/data | cut -c1-64)
	dd if=/tmp/data of=/dev/$1 bs=1M seek=32 conv=fsync 2> /dev/null || { echo "write failed"; return 1; }
	cached_out
	[ "$(part_sum $1 32 16)" = "$wrote" ] || { echo "reads back something else"; return 1; }
	dd if=/tmp/data of=/dev/$1 bs=4k seek=8192 oflag=direct count=1000 2> /dev/null || { echo "4k writes failed"; return 1; }
	cached_out
	[ "$(part_sum $1 32 16 iflag=direct)" = "$wrote" ] || { echo "4k writes read back wrong"; return 1; }
	dd if=/dev/$1 of=/dev/null bs=512 count=4 skip=$(($(cat /sys/block/$1/size) - 4)) 2> /dev/null || { echo "cannot read the end"; return 1; }
	echo "checksum $1 $wrote"
	awk -v a=$start '{ printf "%.1f s", $1 - a }' /proc/uptime
}

disk_parallel() { # disk
	cached_out
	want=$(part_sum $1 0 16)
	for n in 1 2 3 4; do
		(for i in 1 2 3; do
			[ "$(part_sum $1 0 16 iflag=direct)" = "$want" ] || echo bad > /tmp/bad-$1-$n
		done) &
		dd if=/dev/zero of=/dev/$1 bs=64k seek=$((768 + n * 32)) count=32 oflag=direct 2> /dev/null || echo bad > /tmp/bad-$1-w$n &
	done
	wait
	set -- /tmp/bad-$1-*
	[ ! -e "$1" ] || { echo "failed: $*"; return 1; }
	echo "4 readers and 4 writers"
}

# How a start reads its disk: big and small pieces, one after the other.
disk_speed() { # disk
	tool speed /dev/$1 1048576 96 && tool speed /dev/$1 131072 96 && tool speed /dev/$1 4096 8 && tool speed /dev/$1 4096 8 random
}

# Both directions at once, with the disks busy and connections that come and go.
vsock_load() { # port
	pids=
	for d in vda sda; do
		[ -b /dev/$d ] || continue
		(while :; do dd if=/dev/$d of=/dev/null bs=128k iflag=direct 2> /dev/null; done) &
		pids="$pids $!"
	done
	tool calls vsock:2:$1 300 > /tmp/calls 2>&1 &
	calls=$!
	tool echo vsock:2:$1 8000000 16 || { kill $pids; return 1; }
	wait $calls || { cat /tmp/calls; kill $pids; return 1; }
	kill $pids
	cat /tmp/calls
}

net_ping() {
	ping -c 5 -i 0.2 -w 10 "$gateway" | tail -2
	ping -c 3 -i 0.2 -s 1400 -w 10 "$gateway" > /dev/null
}

vsock_loopback() {
	tool serve vsock:4294967295:1024 &
	server=$!
	tool echo vsock:1:1024 1000000 4
	status=$?
	kill $server
	return $status
}

rng() {
	name=$(cat /sys/class/misc/hw_random/rng_current)
	echo "$name"
	case $name in virtio*) ;; *) return 1 ;; esac
	dd if=/dev/hwrng of=/tmp/rng bs=4k count=64 2> /dev/null
	size=$(stat -c %s /tmp/rng) packed=$(gzip < /tmp/rng | wc -c)
	echo "$size bytes, $packed compressed"
	[ "$size" -ge 65536 ] && [ "$packed" -ge "$size" ]
}

serial_output() {
	start=$(date +%s%N 2> /dev/null)
	begin=$(cut -d' ' -f1 /proc/uptime)
	dmesg -n 1	# kernel messages would land in the middle
	echo "serial-begin" > /dev/ttyS0
	i=0
	while [ $i -lt 2000 ]; do
		printf 'serial %06d abcdefghijklmnopqrstuvwxyz0123456789\n' $i
		i=$((i + 1))
	done > /tmp/serial
	cat /tmp/serial > /dev/ttyS0
	echo "serial-end $(sha256sum < /tmp/serial | cut -c1-64)" > /dev/ttyS0
	stty -F /dev/ttyS0 > /dev/null
	awk -v a=$begin -v n=$(stat -c %s /tmp/serial) '{ printf "%d bytes in %.1f s", n, $1 - a }' /proc/uptime
}

interrupts() {
	sed 's/^/# /' /proc/interrupts > /dev/ttyS0
	errors=$(awk '/^ *(ERR|MIS):/ { n += $2 } END { print n + 0 }' /proc/interrupts)
	idle=$(awk '/^ *LOC:/ { for (i = 2; i <= n + 1; i++) if ($i == 0) print i - 2 }' n=$(nproc) /proc/interrupts)
	echo "ERR and MIS $errors; CPUs without timer interrupts: ${idle:-none}"
	[ "$errors" = 0 ] && [ -z "$idle" ]
}

kernel_log() {
	ignored='WARNING: See https'
	! grep -q 'QEMU TCG' /proc/cpuinfo || ignored='WARNING: See https|nstable'
	# Where exits are slow, Linux finds its timers too noisy to measure the TSC with.
	! dmesg | grep -q 'could not calculate TSC khz' || ignored='WARNING: See https|nstable'
	dmesg | grep -vE "$ignored" | grep -E 'BUG|WARNING|Call Trace|nstable|lockup|stall|hung|APIC error|nobody cared|I/O error|exception Emask|link is slow|Oops|failed command|MP-BIOS' > /tmp/bad
	head -c 1200 /tmp/bad
	[ ! -s /tmp/bad ]
}
