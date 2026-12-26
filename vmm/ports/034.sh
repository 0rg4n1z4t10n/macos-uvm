# Where the time for each changed name goes.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-s > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
g() { guest $k "$@" 2>&1; }
rm -rf vt; cp -R "$W/vmm" vt; rm -rf vt/hv/build
python3 - vt/hv/src/lib/fuse_server.c <<'P' || exit 1
import re, sys
p = sys.argv[1]; s = open(p).read()
s, n = re.subn(r'fprintf\(stderr, "uvm-vmm: fs request (.*?)\\r\\n", ', lambda m: '{ struct timespec tt; clock_gettime(CLOCK_REALTIME, &tt); fprintf(stderr, "%ld.%06ld fs request ' + m.group(1) + '\\r\\n", tt.tv_sec % 1000, tt.tv_nsec / 1000, ', s)
assert n == 1, n
i = s.index("tt.tv_nsec / 1000"); j = s.index(");\n", i); s = s[:j + 3] + "	}\n" + s[j + 3:]
open(p, "w").write(s)
P
(cd vt/hv && make -j4 > ../../vt.log 2>&1) || { grep -a error vt.log | head; exit 1; }
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core
export UVM_VMM_FS_TRACE=1; begin t; mkdir -p $h/m; for i in $(seq 30); do echo $i > $h/m/$i; done; g "cd $T/m; cat * | md5" > /dev/null; l=$(wc -l < vm-t/vmm.err)
for i in $(seq 30); do echo $((i * 7)) > $h/m/$i; done; g true; tail -n +$((l + 1)) vm-t/vmm.err | tr -d '\r' | cut -c1-100 | head -110
"$B/direct-boot.sh" --stop vm-s > /dev/null 2>&1; none_runs
