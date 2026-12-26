# The new defaults on another Mac, six starts on the HFS+ base, timed from the command and from the VMM's own start
# (UVM_VMM_STARTED), with the first name lookup and web answer; first, what the start costs before the VMM runs (no VM).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -o hostbench "$W/vmm/tools/hostbench.c"
"$B/get-basesystem.sh"; ./hostbench BaseSystem.cdr
/usr/bin/time -l "$B/mkbase.sh" base > mkbase.log 2> mkbase.time; grep -a "made in" mkbase.log | cut -c1-120; grep -E "real" mkbase.time
export NETKEY=$KEY
t() { python3 - "$@" <<'P'
import subprocess, sys, time
n = 10; t0 = time.time()
for _ in range(n): subprocess.run(sys.argv[2:], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print("launch %-28s %6.1f ms" % (sys.argv[1], (time.time() - t0) / n * 1000))
P
}
mkdir -p vm-probe
t "bash -c true" bash -c true
t "sudo -n true" sudo -n true
t "direct-boot.sh, VMM=true" env VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-probe
t "direct-boot.sh NET=1, VMM=true" env NET=1 VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-probe
t "uvm-vmm-core -h" "$W/vmm/hv/build/uvm-vmm-core" -h
export NET=1
web() {
  local dir=vm-$1
  until [ -s "$dir/ready.json" ]; do sleep 0.02; done
  sudo python3 "$B/uvmctl.py" --vsock "$dir" exec --timeout 45 -- /usr/local/uvm/lookup -t github.com 2> /dev/null | python3 -c '
import sys, time
got = [(l.strip(), time.time()) for l in iter(sys.stdin.readline, "")]; t0 = float(open(sys.argv[2] + "/t0").read())
print("NET %-8s %s" % (sys.argv[1], " | ".join("%s %.2f" % (k, t - t0) for k, t in got)))' "$1" "$dir" | tee -a log/net.txt
}
for r in 1 2 3 4 5 6; do
  k=def-$r; mkdir -p "vm-$k"; rm -f "vm-$k/ready.json"
  web "$k" & w=$!
  boot "$k" "$B/direct-boot.sh" base/disk.img "vm-$k"
  [ -s "vm-$k/ready.json" ] && wait $w || kill $w 2> /dev/null
  down "$k"
done
./hostbench base/disk.img
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt") if l.startswith("ROW")]
for i, what in ((3, "from the command"), (4, "from the VMM's start")):
    v = [float(r[i]) for r in rows if r[1].startswith("def-") and r[i] != "-"]
    print("first command %s: %s, average %.2f s over %d" % (what, " ".join("%.2f" % x for x in v), sum(v) / len(v) if v else 0, len(v)))
P
