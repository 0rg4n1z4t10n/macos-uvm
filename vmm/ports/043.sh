# What a request of a shared folder costs when a halted vCPU, the thread that answers, or both stay awake for some microseconds.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-aa > /dev/null 2>&1; gone; h=share/t; mkdir -p $h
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
for round in 1 2; do for mode in T_NONE=1 UVM_VMM_HALT_POLL=50 UVM_VMM_HALT_POLL=200 UVM_VMM_HALT_POLL=1000 "UVM_VMM_HALT_POLL=200 T_SPIN=200" "UVM_VMM_HALT_POLL=1000 T_SPIN=1000"; do
  n=$((n + 1)); export $mode; echo "=== $mode"; begin h$n | cut -c1-40; cp trips share/trips
  guest h$n "cp $M/trips /private/tmp/trips; /private/tmp/trips $T; /private/tmp/trips $T; cd $T; mkdir a; time (i=0; while [ \$i -lt 100 ]; do echo \$i > a/\$i; i=\$((i + 1)); done); time cp -R a b" 2>&1 | grep "real\|us for"
  a=$(ps -o time= -p "$(pgrep -f uvm-vmm-core | head -1)"); sleep 5; echo "idle for 5 s: processor time $a to $(ps -o time= -p "$(pgrep -f uvm-vmm-core | head -1)")"
  "$B/direct-boot.sh" --stop vm-h$n > /dev/null 2>&1; gone; unset T_SPIN UVM_VMM_HALT_POLL
done; done
