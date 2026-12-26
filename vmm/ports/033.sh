# Where the time for each changed name goes, and reads while the host replaces a file.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-q > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
g() { guest $k "$@" 2>&1; }
export UVM_VMM_FS_TRACE=2; begin r; echo 0 > $h/r; g "cat $T/r" > /dev/null
(sleep 1; for i in $(seq 100); do echo $((i + 100)) > $h/r.new; mv $h/r.new $h/r; sleep 0.05; done; touch $h/end) &
g "while ! [ -e $T/end ]; do cat $T/r 2>&1; done" > read.txt; wait; rm $h/end
tr '\0' '0' < read.txt | sed 's/^[0-9][0-9]*$/good/; s,/private/tmp/s/t/,,' | sort | uniq -c | sort -rn | head -4; ok "at last" "$(g "cat $T/r")" 200
echo "=== a log"; : > $h/log
g "tail -n +1 -f $T/log > /private/tmp/followed & sleep 3; kill \$!; cat /private/tmp/followed" > followed.txt & p=$!; sleep 0.7; for i in $(seq 40); do echo "line $i" >> $h/log; sleep 0.03; done; wait $p; ok "followed" "$(cat followed.txt)" "$(cat $h/log)"
"$B/direct-boot.sh" --stop vm-r > /dev/null 2>&1; none_runs
rm -rf vt; cp -R "$W/vmm" vt; rm -rf vt/hv/build
python3 - vt/hv/src/lib/fuse_server.c <<'P' || exit 1
import re, sys
p = sys.argv[1]; s = open(p).read()
s, n = re.subn(r'fprintf\(stderr, "uvm-vmm: fs request (.*?)\\r\\n", ', lambda m: '{ struct timespec tt; clock_gettime(CLOCK_REALTIME, &tt); fprintf(stderr, "%ld.%06ld fs request ' + m.group(1) + '\\\\r\\\\n", tt.tv_sec % 1000, tt.tv_nsec / 1000, ', s)
assert n == 1, n
i = s.index("tt.tv_nsec / 1000"); j = s.index(");\n", i); s = s[:j + 3] + "	}\n" + s[j + 3:]
open(p, "w").write(s)
P
(cd vt/hv && make -j4 > ../../vt.log 2>&1) || { grep -a error vt.log | head; exit 1; }
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core
export UVM_VMM_FS_TRACE=1; begin s; mkdir -p $h/m; for i in $(seq 30); do echo $i > $h/m/$i; done; g "cd $T/m; cat * | md5" > /dev/null; l=$(wc -l < vm-s/vmm.err)
for i in $(seq 30); do echo $((i * 7)) > $h/m/$i; done; g true; tail -n +$((l + 1)) vm-s/vmm.err | tr -d '\r' | cut -c1-100 | head -110
"$B/direct-boot.sh" --stop vm-s > /dev/null 2>&1; none_runs
