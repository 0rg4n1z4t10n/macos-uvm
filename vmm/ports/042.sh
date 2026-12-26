# Where the time of one copy goes.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-z7 > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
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
export UVM_VMM_FS_TRACE=1; k=aa; begin $k; mkdir $h/a; for i in 1 2 3; do echo $i > $h/a/$i; done; g "cp -R $T/a /private/tmp/a; cat $T/a/* > /dev/null"; l=$(wc -l < vm-$k/vmm.err)
g "cd $T; mkdir b; time cp a/1 b/1; time cp a/2 b/2; time cp -X a/3 b/3; time cat a/3 > b/4; time cp a/3 /private/tmp/3; time cp /private/tmp/a/1 b/5; time dd if=/dev/zero of=b/6 bs=1 count=1 2> /dev/null" | grep real
tail -n +$((l + 1)) vm-$k/vmm.err | tr -d '\r' | grep -a "fs request" | sed 's/fs request //;s/ bytes, "/ "/' | awk '{t = $1 - at; if (at) printf "%6.2f ms  ", t * 1000; at = $1; print substr($0, 1, 70)}' | head -150
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs
