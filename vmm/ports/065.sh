# Where the time of a write to the system disk goes: the Mac's own disk, block_cow.c on it, each request of the guest.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; rm -rf vc; cp -R "$W/vmm" vc; rm -rf vc/hv/build
python3 - <<'P' || exit 1
p = "vc/hv/src/lib/block_if.c"; s = open(p).read()
a = "	if (bc->bc_cow != NULL)\n		ret = block_cow_pwritev(bc->bc_cow, iov, iovcnt, offset);\n"; assert s.count(a) == 1
s = s.replace(a, "	struct timespec t0, t1;\n	clock_gettime(CLOCK_MONOTONIC, &t0);\n" + a, 1)
i = s.index(a); j = s.index("	return (ret);", i)
s = s[:j] + "	clock_gettime(CLOCK_MONOTONIC, &t1);\n	fprintf(stderr, \"wrote %lld %zd %d %ld.%06ld %ld\\r\\n\", (long long)offset, ret, iovcnt, t0.tv_sec % 10000, t0.tv_nsec / 1000, (t1.tv_sec - t0.tv_sec) * 1000000 + (t1.tv_nsec - t0.tv_nsec) / 1000);\n" + s[j:]
open(p, "w").write(s.replace("#include <errno.h>\n", "#include <errno.h>\n#include <time.h>\n", 1))
P
make -C vc/hv -j4 > vc.log 2>&1 || { grep -A3 error: vc.log | head -40; exit 1; }
cat > cow.c <<'C'
#include <xhyve/block_cow.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
static ssize_t rd(void *d, const struct iovec *i, int n, off_t o) { ssize_t all = 0; for (int k = 0; k < n; k++) all += pread((int)(long)d, i[k].iov_base, i[k].iov_len, o + all); return all; }
int main(int c, char **v) {
	static char m[64][4096]; struct iovec i[64]; int fd = open(v[1], O_RDONLY), n = atoi(v[3]); (void)c;
	struct block_cow *b = block_cow_open(v[2], fd, lseek(fd, 0, SEEK_END), rd, (void *)(long)fd);
	for (int k = 0; k < 64; k++) i[k] = (struct iovec){m[k], 4096};
	unsigned long long t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); off_t at = 3ll << 30, len = 200 << 20;
	for (off_t o = 0; o < len; o += n * 4096) if (block_cow_pwritev(b, i, n, at + o) != n * 4096) return 1;
	printf("block_cow, %d KB at once: %.0f MB/s\n", n * 4, 200 / ((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t) / 1e9));
}
C
cc -O2 -w -Ivc/hv/src/include -o cow cow.c vc/hv/src/lib/block_cow.c || exit 1
echo "the Mac's disk: $(dd if=/dev/zero of=plain bs=1m count=200 2>&1 | tail -1)"; rm plain; for n in 1 8 32 64; do rm -f cw; ./cow base/disk.img cw $n; done; rm -f cw
k=ar; rm -rf vm-$k; VMM_CORE=$PWD/vc/hv/build/uvm-vmm-core boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
g() { guest $k "$@" 2>&1; }; g "/usr/local/uvm/uvm-init writable /usr/local"
sums() { tail -n +$l vm-$k/vmm.err | tr -d '\r' | awk -v what="$1" '/^wrote/ {n[$3]++; all++; us += $6; if (!from) from = $5; to = $5} END {printf "%s: %d requests in %.2f s, %.2f s of it in the file; sizes", what, all, to - from, us / 1e6; for (s in n) if (n[s] > all / 50) printf " %dx%d", n[s], s; print ""}'; }
for w in "dd if=/dev/zero of=/usr/local/w bs=1m count=100" "dd if=/dev/zero of=/usr/local/w bs=1m count=100 conv=notrunc" "dd if=/dev/zero of=/usr/local/w4 bs=4k count=2560" "cat /usr/local/w /usr/local/w > /usr/local/w2"; do
  l=$(($(wc -l < vm-$k/vmm.err) + 1)); g "time ($w; sync)" | grep "real\|bytes"; sums "$w" | cut -c1-230; done
tail -n +$((l + 200)) vm-$k/vmm.err | grep -a wrote | head -20
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs
