# The first command answered by a static helper of process 1 (uvm.quick=2, quick) before uvm-init starts at all against the agent (code), two signatures and the kernel change (with one signature, live 241 lost at its 17th start: quicker in 7 of 7 pairs, 0.20 s in the middle from process 1 on): the most that one static program for process 1, uvm-init and the agent could save. Nine starts each in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; mv log/rows.txt log/rows-before.txt 2> /dev/null; HFS=hfslater
k=(quick code)
for r in 0 1 2 3 4 5 6; do for i in 0 1; do
  v=${k[$(((i + r) % 2))]}; a=""; [ $v != quick ] || a=" uvm.quick=2"
  BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | grep ROW | cut -c1-200; [ "$(guest hfs-$v-$r 'echo $((6*7))')" = 42 ] || echo "no second command"; [ $r != 0 ] || tail -1 vm-hfs-$v-$r/ready.json; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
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
