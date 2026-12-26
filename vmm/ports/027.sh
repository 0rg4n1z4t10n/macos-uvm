# A file that changes in place, with the requests; then with another inode number after each change.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-f > /dev/null 2>&1; none_runs; h=share/t; export UVM_VMM_FS_TRACE=1
t() { local n; n=$(wc -l < vm-$k/vmm.err); echo "=== $1"; eval "$2"; sleep 0.3; tail -n +$((n + 1)) vm-$k/vmm.err | grep -a "virtio-fs\|fs request" | sed 's/uvm-vmm: fs request//' | grep -v "^ 17" | cut -c1-90 | head -30; }
all() {
  t "new" 'echo first > $h/a; guest $k "cat $T/a"'
  for w in other "rather longer" s fourth; do t "changed" "echo $w > \$h/a"; t "read" 'guest $k "cat $T/a"'; done
}
begin g; all
"$B/direct-boot.sh" --stop vm-g > /dev/null 2>&1; none_runs
rm -rf vt; cp -R "$W/vmm" vt; rm -rf vt/hv/build
python3 - vt/hv/src/lib/fuse_server.c <<'P' || exit 1
import sys
p = sys.argv[1]; s = open(p).read()
for a, b in [("	fill_attr(fs, st, &e->attr);\n", "	fill_attr(fs, st, &e->attr);\n	e->attr.ino += (e->nodeid & 0xffff) << 34;\n"),
             ("	pthread_mutex_unlock(&fs->lock);\n	fill_entry(fs, st, e);\n", "	pthread_mutex_unlock(&fs->lock);\n	fill_entry(fs, st, e);\n"),
             ("	return (e != 0 ? e : reply_attr(r, &st));\n", "	if (e != 0) return (e);\n	e = reply_attr(r, &st);\n	((struct attr_out *)(void *)r->scratch->out)->attr.ino += (r->node->id & 0xffff) << 34;\n	return (e);\n")]:
    assert s.count(a) == 1, a
    s = s.replace(a, b)
open(p, "w").write(s)
P
make -C vt/hv -j4 > vt.log 2>&1 || { grep -A3 error: vt.log | head -40; exit 1; }
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core; echo "##### another inode number for each"; begin i; all; "$B/direct-boot.sh" --stop vm-i > /dev/null 2>&1; none_runs
