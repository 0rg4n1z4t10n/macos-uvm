# uvm-start, one program for a prepared VM's start, against direct-boot.sh: launch cost without a VM, then six starts
# taking turns, timed from the command and from the VMM's start, with the first name lookup and web answer.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -o hostbench "$W/vmm/tools/hostbench.c"
"$B/get-basesystem.sh"; ./hostbench BaseSystem.cdr
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-probe > /dev/null 2>&1; ls -l base/
t() { python3 - "$@" <<'P'
import subprocess, sys, time
n = 10; t0 = time.time()
for _ in range(n): subprocess.run(sys.argv[2:], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print("launch %-28s %6.1f ms" % (sys.argv[1], (time.time() - t0) / n * 1000))
P
}
t "bash -c true" bash -c true
t "direct-boot.sh, VMM=true" env VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-probe
t "uvm-start, VMM=true" env VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/uvm-start" base/disk.img vm-probe
VMM_CORE=/usr/bin/echo FOREGROUND=1 "$B/uvm-start" base/disk.img vm-probe; ls -l vm-probe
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
    prog-*) boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
    sh-*) boot "$k" "$B/direct-boot.sh" base/disk.img "vm-$k" ;;
  esac
  [ -s "vm-$k/ready.json" ] && wait $w || kill $w 2> /dev/null
  down "$k"
}
one prog-1; one sh-1; one sh-2; one prog-2; one prog-3; one sh-3
./hostbench base/disk.img
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt") if l.startswith("ROW")]
for k in ("prog", "sh"):
    for i, what in ((3, "from the command"), (4, "from the VMM's start")):
        v = [float(r[i]) for r in rows if r[1].startswith(k + "-") and len(r) > i and r[i] != "-"]
        print("%s, first command %s: %s, average %.2f s over %d" % (k, what, " ".join("%.2f" % x for x in v), sum(v) / len(v) if v else 0, len(v)))
P
