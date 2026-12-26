# Where the time of the first "writable" goes.
#starts 4
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; w=/usr/local/uvm/uvm-init; rm -rf wt; cp -R "$W/vmm/guest" wt; rm -rf wt/build; mkdir -p share
python3 - <<'P' || exit 1
import re
p = "wt/writable.c"; s = open(p).read()
def put(a, b):
    global s
    assert s.count(a) == 1, a
    s = s.replace(a, b)
put("/* HFS+'s arguments", '#include <time.h>\nstatic uint64_t last_mark;\nstatic bool mark(const char *what) { uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); if (last_mark) fprintf(stderr, "%s %.1f ms, ", what, (double)(t - last_mark) / 1e6); last_mark = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); return true; }\n/* HFS+\'s arguments')
put("	if ((in_use(raw) && !check(raw)) || !update(device, fs->f_mntonname))", '	mark("");\n	if ((in_use(raw) && !check(raw)) || !mark("in use?") || !update(device, fs->f_mntonname) || !mark("mounted for writing"))')
put("fcntl(fd, F_SETSIZE, &size) == 0 && fsync(fd) == 0 && fcntl", 'fcntl(fd, F_SETSIZE, &size) == 0 && mark("file made") && (getenv("T_NOSYNC") || fsync(fd) == 0) && mark("synced") && fcntl')
put("		if (sysctl(name, sizeof name / sizeof *name, NULL, NULL, NULL, 0) == 0)", '		mark("closed");\n		if (sysctl(name, sizeof name / sizeof *name, NULL, NULL, NULL, 0) == 0 && mark("journal on"))')
open(p, "w").write(s)
P
make -C wt build/uvm-init-x86_64 > wt.log 2>&1 || make -C wt > wt.log 2>&1 || { tail -20 wt.log; exit 1; }
cp wt/build/uvm-init-x86_64 share/timed 2> /dev/null || cp wt/build/uvm-init share/timed || exit 1
for i in 1 2; do for nosync in "" T_NOSYNC=1; do k=az$i$nosync; rm -rf vm-$k; begin $k > /dev/null
  guest $k "cp $M/timed /private/tmp/timed; time env $nosync /private/tmp/timed writable /usr/local/n; time $w writable /usr/local/n2; mount | head -1" 2>&1 | grep -v "user\|sys\|^$" | tr '\n' ' '; echo "$nosync"
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done; done
