# What a request of a shared folder costs, by who answers it: a thread that is woken, one that waits awake, the vCPU itself.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-x > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
rm -rf vt; cp -R "$W/vmm" vt; rm -rf vt/hv/build; (cd vt && patch -p2 < "$W/vmm/ports/fs-modes.patch") || exit 1
make -C vt/hv -j4 > vt.log 2>&1 || { grep -A3 error: vt.log | head -40; exit 1; }
cat > trips.c <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>
static int up(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
int main(int argc, char **argv) {
	static double t[1000];
	struct stat st; char name[1024];
	for (int i = 0; i < 1000; i++) {
		snprintf(name, sizeof(name), "%s/none%ld.%d", argv[argc - 1], (long)time(NULL), i);
		unsigned long long at = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
		stat(name, &st);
		t[i] = (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - at) / 1000;
	}
	qsort(t, 1000, sizeof(*t), up);
	printf("us for a name: median %.0f, tenth %.0f, 99 of 100 %.0f\n", t[500], t[100], t[990]);
}
C
cc -O2 -arch x86_64 -o trips trips.c || exit 1
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core; n=0
for round in 1 2; do for mode in "" T_SPIN=100 T_SPIN=1000 T_INLINE=1 "T_INLINE=1 T_SPIN=1000"; do
  n=$((n + 1)); eval "export $mode"; begin m$n > /dev/null; cp trips share/trips; echo "=== ${mode:-a thread that is woken}"
  guest m$n "cp $M/trips /private/tmp/trips; /private/tmp/trips $T; cd $T; mkdir a; time (i=0; while [ \$i -lt 300 ]; do echo \$i > a/\$i; i=\$((i + 1)); done); time cp -R a b; time cat a/* > /dev/null" 2>&1 | grep "real\|us"
  "$B/direct-boot.sh" --stop vm-m$n > /dev/null 2>&1; none_runs; unset T_SPIN T_INLINE
done; done
