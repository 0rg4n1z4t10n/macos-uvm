# What /sbin/mount_virtiofs passes to mount(2), and which part of its time that call takes.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; mkdir -p two three; w=/usr/local/uvm/uvm-init
g() { guest $k "$@" 2>&1; }
cat > see.c <<'C'
#include <errno.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <time.h>
static void show(const char *what, const void *p) {
	unsigned char b[64]; mach_vm_size_t got = 0;
	if (mach_vm_read_overwrite(mach_task_self(), (mach_vm_address_t)p, sizeof b, (mach_vm_address_t)b, &got)) { fprintf(stderr, "%s: not readable\n", what); return; }
	fprintf(stderr, "%s:", what); for (int i = 0; i < 64; i++) fprintf(stderr, "%s%02x", i % 8 ? "" : " ", b[i]);
	fprintf(stderr, " \""); for (int i = 0; i < 40; i++) fputc(b[i] >= 32 && b[i] < 127 ? b[i] : '.', stderr); fprintf(stderr, "\"\n");
}
static int my_mount(const char *type, const char *dir, int flags, void *data) {
	unsigned long long t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), from = 0;
	fprintf(stderr, "mount(%s, %s, 0x%x) after start\n", type, dir, flags); show("data", data);
	void *first[2] = {0}; mach_vm_size_t got; mach_vm_read_overwrite(mach_task_self(), (mach_vm_address_t)data, 16, (mach_vm_address_t)first, &got);
	for (int i = 0; i < 2; i++) if ((unsigned long long)first[i] > 0x100000000ull) show(i ? "second" : "first", first[i]);
	t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); int r = mount(type, dir, flags, data), e = errno;
	fprintf(stderr, "= %d %s in %.2f ms\n", r, r ? strerror(e) : "", (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t) / 1e6); errno = e; (void)from; return r;
}
__attribute__((used, section("__DATA,__interpose"))) static const struct { const void *a, *b; } i[] = {{my_mount, mount}};
C
cc -O2 -arch x86_64 -dynamiclib -w -o see.dylib see.c && codesign -f -s - see.dylib || exit 1
otool -L /sbin/mount_virtiofs | tail -n +2 | cut -d'(' -f1; mkdir -p here; echo "=== on the host"; DYLD_INSERT_LIBRARIES=$PWD/see.dylib /sbin/mount_virtiofs sometag here 2>&1 | head -12
for i in 1 2; do k=ak$i; rm -rf vm-$k; SHARES="two=$PWD/two
three=$PWD/three" boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
  python3 "$B/uvmctl.py" --vsock vm-$k put see.dylib /private/tmp/see.dylib
  g "$w writable /src /src2; for d in 'two /src' 'three /src2'; do time DYLD_INSERT_LIBRARIES=/private/tmp/see.dylib /sbin/mount_virtiofs \$d; done; ls /src" | grep -v "^$\|user\|sys"
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done
