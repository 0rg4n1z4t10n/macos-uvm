# Where the first name lookup waits, on the HFS+ base with the fast settings: the memory that the kernel takes into use 5 s after its start (base), 60 s after it (late), late with a lookup by our own service beforehand (look). Six starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
cp log/warm.txt "$W/vmm/guest/build/warm"; rm -rf hfscode; mounted hfsimage hfsall; export HFS=hfsall; cat hfsall/disk.img > /dev/null
net() { # as soon as a command runs: address, name found, web answer, on the host's clock and by the kernel's
  guest "$1" '/usr/local/uvm/lookup -t github.com & until [ -s /var/run/uvm-net.txt ]; do sleep 0.02; done; echo address; wait' 2> /dev/null | python3 -c '
import sys, time
t0, tag = float(open("vm-%s/t0" % sys.argv[1]).read()), sys.argv[1]
print("NET", tag, " ".join("%s %.2f" % (l.strip().replace(" ", "_"), time.time() - t0) for l in iter(sys.stdin.readline, "")))' "$1" | tee -a log/net.txt
}
k=(base late look)
for r in 1 2 3 4 5 6; do
  for i in 0 1 2; do
    v=${k[$(((i * (r % 2 ? 1 : 2) + r) % 3))]} later=60000 a=""
    case $v in base) later=5000 ;; look) a=uvm.look=1 ;; esac
    UVM_VMM_PAGES_LATER=$later BOOT_ARGS="$KCARGS $a" one hfs-$v-$r | grep -v kcboot; net hfs-$v-$r
    [ $r = 6 ] && guest hfs-$v-6 'sleep 1; /usr/local/uvm/lookup github.com | grep "ms"; sysctl vm.page_free_count'
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/169-boots.txt
grep NET log/169-boots.txt; python3 "$H/ci/marks.py" log/rows.txt base late look; tail -12 log/169-boots.txt | cut -c1-300
python3 - <<'P'
import re, statistics
got = {}
for l in open("log/net.txt"):
    m = re.match(r"NET hfs-(\w+)-\d+ .*address ([\d.]+)", l); t = dict(re.findall(r"(started|address|lookup|answer)\S* ([\d.]+)", l))
    if m and "answer" in t: got.setdefault(m[1], []).append([float(t[k]) for k in ("started", "address", "lookup", "answer")])
for k, v in got.items(): print("%-5s started %.2f address %.2f lookup %.2f answer %.2f  (%d)" % ((k,) + tuple(statistics.median(c) for c in zip(*v)) + (len(v),)))
P
