# 081 lost its Mac during hvbench par's first row, before any VM, so the order is now: UVM_VMM_FILL (the VMM's own hidden
# processor uses guest memory once, at low priority) against none in six starts taking turns, with 512 MB used at once after
# the first command and 512 MB more 20 s later, and the VMM's resident memory; uvm-start's events; hvbench par last.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -o hostbench "$W/vmm/tools/hostbench.c"
cc -O2 -mmacosx-version-min=11.0 -o memnow "$W/vmm/guest/memnow.c" || exit 1
cc -O2 -o hvbench "$W/vmm/tools/hvbench.c" -framework Hypervisor && codesign -f -s - --entitlements "$W/vmm/tools/hv.entitlements" hvbench
guard
"$B/get-basesystem.sh"; ./hostbench BaseSystem.cdr
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
echo "client: wait-ready -- COMMAND. ROW: agent, first command, first command from the VMM's start"
mem() {
  local d=vm-$1 uc=(sudo python3 "$B/uvmctl.py" --vsock "vm-$1")
  [ -s "$d/ready.json" ] || return
  "${uc[@]}" put -m 755 memnow /tmp/memnow
  echo "RSS $1 after the first command: $(ps -o rss= -p "$(pgrep -f uvm-vmm-core | head -1)") KB" | tee -a log/rows.txt
  "${uc[@]}" exec --timeout 200 -- /bin/sh -c "/tmp/memnow 512; sleep 20; /tmp/memnow 512" 2> /dev/null |
    grep "^use" | tr '\n' ' ' | sed "s/^/MEM $1 /" | tee -a log/rows.txt; echo
  echo "RSS $1 after 1 GB used: $(ps -o rss= -p "$(pgrep -f uvm-vmm-core | head -1)") KB" | tee -a log/rows.txt
  grep -a "uvm-vmm: fill" "$d/vmm.err" | tail -2
}
one() {
  local k=$1
  guard
  case $k in
    fill-*) UVM_VMM_FILL=up boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
    off-*) boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
  esac
  mem "$k"; cp "vm-$k/vmm.err" "log/vmm-$k.txt" 2> /dev/null
  down "$k"
}
one off-1; one fill-1; one fill-2; one off-2; one off-3; one fill-3
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
for k in ("off", "fill"):
    v = [float(r[3]) for r in rows if r[0] == "ROW" and r[1].startswith(k + "-") and len(r) > 3 and r[3] != "-"]
    print("%s, first command from the command: %s, average %.2f s over %d" % (k, " ".join("%.2f" % x for x in v), sum(v) / len(v) if v else 0, len(v)))
    m = [r for r in rows if r[0] == "MEM" and r[1].startswith(k + "-")]
    for r in m:
        print("  %s: 512 MB at once in %s s, 20 s later in %s s" % (r[1], r[7] if len(r) > 7 else "-", r[17] if len(r) > 17 else "-"))
P
guard
mkdir -p vm-ev/vsock
sudo python3 "$B/uvmctl.py" --vsock vm-ev wait-ready --timeout 100 -- /usr/bin/true > log/events-ready.json 2>&1 & w=$!
for _ in $(seq 60); do [ -S vm-ev/vsock/00000002.00001b9f ] && break; sleep 0.05; done
( UVM_VMM_FILL=up EVENTS_FD=3 "$B/uvm-start" base/disk.img vm-ev 3> log/events.json > /dev/null 2>&1; echo "uvm-start exit $?" > log/events.exit ) &
wait $w && echo "events: guest ready"
pid=$(pgrep -f "uvm-start base/disk.img vm-ev" | head -1)
kill -TERM "$pid"; for _ in $(seq 40); do [ -s log/events.exit ] && break; sleep 0.5; done
[ -s log/events.exit ] && echo "events: stopped by SIGTERM (power button)" || { echo "events: SIGTERM didn't stop it in 20 s, SIGQUIT"; kill -QUIT "$pid"; sleep 12; }
cat log/events.json log/events.exit 2> /dev/null
down ev
guard
./hvbench -m 256 -t 60 par | tee log/par.txt
