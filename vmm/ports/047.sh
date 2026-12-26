# Where the time of "writable" and of the first mount of a shared folder goes.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; mkdir -p two three; w=/usr/local/uvm/uvm-init
g() { guest $k "$@" 2>&1; }
cat > steps.c <<'C'
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
static double t0;
static double ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static void step(const char *what, int r) { double t = ms(); printf("%8.2f ms %s%s%s\n", t - t0, what, r ? ": " : "", r ? strerror(errno) : ""); t0 = ms(); }
int main(void) {
	struct { const char *device; uid_t uid; gid_t gid; mode_t mask; uint32_t encoding; struct timezone zone; int flags, a, b, c; } args = {0, -1, -1, (mode_t)-1, -1, {0, 0}, -1, 0, 0, 0};
	struct stat st; char dev[64];
	t0 = ms(); step("nothing", 0);
	step("stat", stat("/", &st)); snprintf(dev, sizeof dev, "/dev/%s", devname(st.st_dev, S_IFBLK)); args.device = dev; step(dev, 0);
	sync(); step("sync", 0);
	step("mount", mount("hfs", "/", MNT_UPDATE | MNT_NOATIME, &args));
	step("mkdir", mkdir("/src", 0755)); step("mkdir", mkdir("/src2", 0755)); sync(); step("sync", 0);
}
C
cc -O2 -arch x86_64 -w -o steps steps.c || exit 1
for i in 1 2 3; do k=ai$i; rm -rf vm-$k; SHARES="two=$PWD/two
three=$PWD/three" boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
  python3 "$B/uvmctl.py" --vsock vm-$k put steps /private/tmp/steps; g "chmod 755 /private/tmp/steps; time /private/tmp/steps; time /sbin/mount_virtiofs; time /sbin/mount_virtiofs; time mount_virtiofs two /src; time mount_virtiofs three /src2; time ls /src; umount /src; time mount_virtiofs two /src" | grep "real\|ms"
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done
