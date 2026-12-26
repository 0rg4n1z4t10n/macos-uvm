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

tree_sum() { (cd "$1" && find . -type f -exec sha256sum {} + | sort | sha256sum | cut -c1-64); }

share() { # checksum of what the host put there
	mkdir -p /share /look
	mount -t virtiofs share /share && mount -t virtiofs look /look || return 1
	got=$(tree_sum /share/from-host)
	[ "$got" = "$1" ] || { echo "read $got, the host wrote $1"; return 1; }
	[ "$(tree_sum /look/from-host)" = "$1" ] || { echo "the read-only one differs"; return 1; }
	[ "$(stat -c %u:%g /share/from-host)" = 0:0 ] || { echo "belongs to $(stat -c %u:%g /share/from-host)"; return 1; }
	for f in new from-host/1; do (echo x > /look/$f) 2> /dev/null && { echo "wrote to $f of the read-only one"; return 1; }; done
	rm /look/from-host/1 2> /dev/null && { echo "removed from the read-only one"; return 1; }
	# Links are the guest's.
	[ "$(cat /share/etc-link/marker 2> /dev/null)" != host ] || { echo "a link led out of the folder"; return 1; }

	cd /share && mkdir -p from-guest/a/b && cd from-guest || return 1
	head -c 5000000 /dev/urandom > big && cp big a/copy && cmp big a/copy || return 1
	mv a c && mv c/b d && cmp big c/copy || return 1
	echo one > f && ln f c/hard && echo two >> c/hard && [ "$(cat f)" = "one
two" ] || { echo "hard links"; return 1; }
	rm f && [ "$(stat -c %h c/hard)" = 1 ] || { echo "a hard link's count"; return 1; }
	ln -s c/hard soft && [ "$(cat soft)" = "one
two" ] || { echo "symbolic links"; return 1; }
	exec 5<> gone; echo still > gone; rm gone; [ "$(cat <&5)" = still ] || { echo "a removed file that is open"; return 1; }
	exec 5>&-
	echo 1 > swap && echo 22 > swap.new && mv swap.new swap && [ "$(cat swap)" = 22 ] || { echo "a file replaced"; return 1; }
	chmod 700 swap && [ "$(stat -c %a swap)" = 700 ] && touch -d '2001-02-03 04:05:06' swap && [ "$(stat -c %Y swap)" = 981173106 ] ||
		{ echo "mode and time: $(stat -c '%a %Y' swap)"; return 1; }
	mkdir many && i=0 && while [ $i -lt 1000 ]; do echo $i > many/$i; i=$((i + 1)); done
	[ "$(ls many | wc -l)" = 1000 ] && rm many/1* && [ "$(ls many | wc -l)" = 888 ] || { echo "$(ls many | wc -l) files"; return 1; }
	rmdir many 2> /dev/null && { echo "removed a full folder"; return 1; }
	tar -c -C /share/from-host . | tar -x -C d && [ "$(tree_sum d)" = "$1" ] || { echo "unpacked something else"; return 1; }
	cd /
	df /share | tail -1
	echo "share-sum $(tree_sum /share/from-guest)" > /dev/ttyS0
}

share_random() { # several files at once, one of them on two mounts of the same folder
	pids=
	for i in 1 2 3 4; do tool files /share/random$i "$1" & pids="$pids $!"; done
	for p in $pids; do wait $p || return 1; done
	rm /share/random*
}

share_speed() {
	cd /share || return 1
	ms() { awk '{ printf "%d", $1 * 1000 }' /proc/uptime; }
	took() { echo "$1 $(($(ms) - begin)) ms;"; begin=$(ms); }
	begin=$(ms)
	dd if=/dev/zero of=speed bs=1M count=200 2> /dev/null && took "200 MB written in"
	cached_out; begin=$(ms)
	dd if=speed of=/dev/null bs=1M 2> /dev/null && took "read in"
	rm speed; begin=$(ms)
	mkdir small && (cd small && i=0 && while [ $i -lt 2000 ]; do : > $i; i=$((i + 1)); done) && took "2000 files made in"
	cached_out; begin=$(ms)
	ls -l small | wc -l > /dev/null && took "listed with their attributes in"
	find small -type f -exec cat {} + && took "read in"
	rm -r small && took "removed in"
}

# NET=user (gvproxy): an address by DHCP in its subnet, with its gateway and name server.
net_dhcp() {
	udhcpc -i eth0 -n -q -t 5 -T 2 -s /bin/dhcp.sh
	ip -4 addr show eth0 | grep inet
	ip route | grep default
	cat /etc/resolv.conf
	ip -4 addr show eth0 | grep -q 'inet 192\.168\.127\.' && ip route | grep -q 'default via 192.168.127.1'
}

# GitHub answers through gvproxy, by name.
net_github() {
	printf 'HEAD / HTTP/1.0\r\nHost: github.com\r\n\r\n' | nc -w 10 github.com 80 > /tmp/github
	head -3 /tmp/github
	head -1 /tmp/github | grep -q '^HTTP/1\.[01] 30[178]'
}

# What runner/recovery/layer.sh fetches while `uvm build` runs in the VM, through gvproxy: the runner's latest release
# from GitHub's API without a token, then its macOS archive by HTTPS, checked against the release's SHA-256.
net_runner() {
	wget -q -T 20 -O /tmp/release https://api.github.com/repos/actions/runner/releases/latest || { echo "GitHub's API: no answer"; return 1; }
	ver=$(grep -o '"tag_name": *"v[^"]*"' /tmp/release | head -n1 | sed 's/.*"v//; s/"$//')
	sha=$(sed 's/\\u003e/>/g' /tmp/release | grep -o 'BEGIN SHA osx-x64 -->[0-9a-f]\{64\}' | head -n1 | sed 's/.*-->//')
	[ -n "$ver" ] && [ -n "$sha" ] || { echo "no version or checksum in the release"; head -c 300 /tmp/release; return 1; }
	t0=$(date +%s)
	got=$(wget -q -T 30 -O - "https://github.com/actions/runner/releases/download/v$ver/actions-runner-osx-x64-$ver.tar.gz" | sha256sum | cut -c1-64)
	echo "runner $ver for macOS in $(( $(date +%s) - t0 )) s"
	[ "$got" = "$sha" ] || { echo "checksum $got, the release says $sha"; return 1; }
}

# A large file by plain HTTP through gvproxy (Ubuntu's frozen noble index): its SHA-256, which the workflow compares
# with the host's own download, so damaged data shows apart from TLS.
net_http() {
	t0=$(date +%s)
	got=$(wget -q -T 30 -O - http://archive.ubuntu.com/ubuntu/dists/noble/Contents-amd64.gz | tee /tmp/big | sha256sum | cut -c1-64)
	echo "http-sha256 $got $(wc -c < /tmp/big) bytes in $(( $(date +%s) - t0 )) s"
	rm -f /tmp/big
	[ -n "$got" ]
}

# busybox's TLS to a few sites through gvproxy.
net_https() {
	bad=0
	for u in https://github.com/ https://api.github.com/ https://www.google.com/ https://archive.ubuntu.com/; do
		if wget -q -T 10 -O /dev/null "$u" 2> /tmp/err; then echo "$u ok"; else echo "$u: $(tr '\n' ' ' < /tmp/err)"; bad=1; fi
	done
	[ $bad = 0 ]
}

# TCP to the host's own address and to gvproxy's way to the host (192.168.127.254), where the host listens on PORT, is
# refused; linuxguest.sh checks on its side that nothing arrived. (UDP: vmm/net/test/run.sh, as busybox's nc has no -u.)
net_refused() { # host-address port
	ip -4 addr show eth0 | grep -q 'inet 192\.168\.127\.' || { echo "no address from gvproxy"; return 1; }
	bad=0
	for ip in "$1" 192.168.127.254; do
		if nc -w 3 "$ip" "$2" < /dev/null; then echo "tcp to $ip:$2 connected"; bad=1; else echo "tcp to $ip:$2 refused"; fi
	done
	[ $bad = 0 ]
}
