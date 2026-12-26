# 073 again with the collection patched once per key (073 paid a fresh copy and patch in each start): PAGES_LATER off (def)
# against 5000 (lat), taking turns, eight starts, with the network card; first command, first name lookup and web answer.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -o hostbench "$W/vmm/tools/hostbench.c"
"$B/get-basesystem.sh"; ./hostbench BaseSystem.cdr
/usr/bin/time -l "$B/mkbase.sh" base > mkbase.log 2> mkbase.time; grep -a "made in\|disk.img:" mkbase.log | cut -c1-200
grep -E "real|maximum resident|page reclaims|page faults|block input|block output|involuntary" mkbase.time
ls -ls base/
export NET=1 NETKEY=$KEY
# web TAG: from the VM's start (t0) to each line of a name lookup, a connection and an answered request on the internet.
web() {
  local dir=vm-$1
  until [ -s "$dir/ready.json" ]; do sleep 0.02; done
  sudo python3 "$B/uvmctl.py" --vsock "$dir" exec --timeout 45 -- /usr/local/uvm/lookup -t github.com 2> /dev/null | python3 -c '
import sys, time
got = [(l.strip(), time.time()) for l in iter(sys.stdin.readline, "")]; t0 = float(open(sys.argv[2] + "/t0").read())
print("NET %-8s %s" % (sys.argv[1], " | ".join("%s %.2f" % (k, t - t0) for k, t in got)))' "$1" "$dir" | tee -a log/net.txt
}
one() {
  local k=$1 w; mkdir -p "vm-$k"; rm -f "vm-$k/ready.json"
  web "$k" & w=$!
  case $k in
    lat-*) boot "$k" env UVM_VMM_PAGES_LATER=5000 "$B/direct-boot.sh" base/disk.img "vm-$k" ;;
    def-*) boot "$k" "$B/direct-boot.sh" base/disk.img "vm-$k" ;;
  esac
  [ -s "vm-$k/ready.json" ] && wait $w || kill $w 2> /dev/null
  down "$k"
}
for r in 1 2 3 4; do
  if ((r % 2)); then one def-$r; one lat-$r; else one lat-$r; one def-$r; fi
done
./hostbench base/disk.img
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt") if l.startswith("ROW")]
for k in ("def", "lat"):
    v = [float(r[3]) for r in rows if r[1].startswith(k + "-") and r[3] != "-"]
    print("%s: first command %s, average %.2f s over %d of %d" % (k, " ".join("%.2f" % x for x in v), sum(v) / len(v) if v else 0, len(v), sum(r[1].startswith(k + "-") for r in rows)))
P
