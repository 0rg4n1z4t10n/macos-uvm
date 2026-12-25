# 241 with the kernel's check of the library cache off for good, in both forms: the VMM puts it on at the guest's first call, which the helper makes before any program has mapped the cache, so with two signatures its shell never ran (none of 7).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; mv log/rows.txt log/rows-before.txt 2> /dev/null; HFS=hfslater; export UVM_VMM_CACHE_LATER=0 UVM_VMM_SET="vm_page_bucket_count=131072,preheat_min_bytes=32768:262144,cs_system_enforcement_enable=1:0"
k=(quick code)
for r in 0 1 2 3 4 5 6 7; do for i in 0 1; do
  v=${k[$(((i + r) % 2))]}; a=""; [ $v != quick ] || a=" uvm.quick=2"
  BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | grep ROW | cut -c1-200; [ "$(guest hfs-$v-$r 'echo $((6*7))')" = 42 ] || echo "no second command"; [ $r != 0 ] || grep -h cs_system vm-hfs-$v-$r/vmm.err; [ $r != 0 ] || tail -1 vm-hfs-$v-$r/ready.json; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
done; done
python3 - <<'P'
import re, statistics as s
rows = {}
for l in open("log/rows.txt"):
    m = re.match(r"ROW hfs-(quick|code)-([1-9]) +(\S+) (\S+) (\S+) .*process-1 (\S+)", l)
    if m and m[4] != "-": rows.setdefault(m[1], {})[int(m[2])] = float(m[5])
for k, v in rows.items(): print("VMM START TO THE FIRST COMMAND %-5s n %d median %.2f mean %.2f min %.2f max %.2f" % (k, len(v), s.median(v.values()), s.mean(v.values()), min(v.values()), max(v.values())))
for k in ("quick",):
    d = [rows[k][r] - rows["code"][r] for r in rows.get(k, {}) if r in rows.get("code", {})]
    if d: print("%s against code, pair by pair: median %+.2f, quicker in %d of %d" % (k, s.median(d), sum(x < 0 for x in d), len(d)))
P
