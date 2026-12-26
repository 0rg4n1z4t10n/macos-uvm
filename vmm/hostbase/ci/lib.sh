# Sourced by the session's scripts (vmm/hostbase/live), in $OUT.
W=$GITHUB_WORKSPACE B=$W/vmm/ci H=$W/vmm/hostbase
KEY=com.apple.security.uvm-names-network-interfaces
HOSTKC=/System/Library/KernelCollections/BootKernelExtensions.kc
build() {
  make -C "$W/vmm/hv" -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 || { grep -B2 -A3 error make.log | head -40 | grep . || tail -20 make.log; return 1; }
  make -C "$W/vmm/guest" > make-guest.log 2>&1 || { tail -20 make-guest.log; return 1; }
  make -C "$H"
}
now() { python3 -c 'import time; print(time.time())'; }
guest() { local t=$1; shift; ${NET:+sudo ${UVMCTL_TIMES:+--preserve-env=UVMCTL_TIMES}} python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 60 -- /bin/sh -c "$*"; }
# When the kernel's start reached a point (UVM_VMM_WATCH), for vmm/kernel/steps.py.
steps() { grep "^watch" "vm-$1/vmm.err" > "log/steps-$1.txt"; awk '/no symbol/ {next} {printf "%s %s | ", $2, $3} END {print ""}' "log/steps-$1.txt" | cut -c1-900; }
# gone PID: no such process, or one that only waits to be collected; asked twice, half a second apart.
gone() { local s; for _ in 1 2; do s=$(ps -o stat= -p "$1" 2> /dev/null); case $s in ''|Z*) ;; *) return 1 ;; esac; sleep 0.5; done; }
# boot TAG COMMAND... [with VMDIR for the VM's folder]: times one start, from the command to process 1's agent (ready) and to a command's end.
boot() {
  local tag=$1 dir=vm-$1 w g; shift
  mkdir -p "$dir/vsock"; rm -f "$dir/ready.json" "$dir/uvm-vmm.pid" "$dir/vmm.t" "$dir"/vsock/00000002.*
  ${NET:+sudo} python3 "$B/uvmctl.py" --vsock "$dir" wait-ready --t0 "$dir/t0" --timeout "${LIMIT:-100}" -- ${WEB:-${FIRST:-/bin/sh} -c true} > "$dir/ready.json" 2> "$dir/ready.err" & w=$!
  for _ in $(seq 60); do [ -S "$dir/vsock/00000002.00001b9f" ] && break; sleep 0.05; done
  now > "$dir/t0"
  UVM_T0=$(cat "$dir/t0") UVM_VMM_STARTED=$PWD/$dir/vmm.t VMDIR=$dir "$@" > "$dir/start.log" 2>&1 || { echo "$tag: not started"; tail -5 "$dir/start.log"; }
  ( pid=$(cat "$dir/uvm-vmm.pid" 2> /dev/null); while [ -n "$pid" ] && ! gone "$pid"; do sleep 0.5; done; sleep 1; echo "$tag: the VMM has ended (${pid:-never ran})" >> "$dir/ready.err"; ${NET:+sudo} kill $w ) 2> /dev/null & g=$!
  wait $w; kill $g 2> /dev/null; wait $g 2> /dev/null
  [ -s "$dir/ready.json" ] && guest "$tag" "cd /var/run; cat uvm-init.txt; ${NET:+until [ -s uvm-net.txt ]; do sleep 0.1; done; echo net \$(cat uvm-net.txt)}" 2> /dev/null | tr '\n' ' ' > "$dir/marks.txt"
  python3 - "$tag" "$dir" <<'P' | tee -a log/rows.txt
import json, sys
tag, d = sys.argv[1:]
def read(name):
    try: return open(d + "/" + name).read()
    except OSError: return ""
t0 = float(read("t0"))
ready = json.loads(read("ready.json").splitlines()[0])["t"] if read("ready.json").strip() else None
cmd = ([json.loads(l).get("t") for l in read("ready.json").splitlines()[1:]] or [None])[0]
told = json.loads(read("ready.json").splitlines()[0]).get("guest", {}) if ready else {}
vmm = cmd + t0 - float(read("vmm.t")) if cmd and read("vmm.t").strip() else None
print("ROW %-14s %s | guest: %sagent %s" % (tag, " ".join("%.2f" % x if x else "-" for x in (ready, cmd, vmm)), read("marks.txt"), " ".join("%s %.6f" % (k[:-2], told[k] / 1e9) for k in ("startNs", "listenNs", "nowNs") if k in told)))
P
  grep -a "kcboot:\|changed since\|map of host" "$dir/vmm.err" | head -4
  sed "s/^/$tag /" "$dir/ready.json" >> log/ready.txt
  cp "$dir/serial.log" "log/serial-$tag.log" 2> /dev/null; cp "$dir/vmm.err" "log/vmm-$tag.err" 2> /dev/null
  [ -s "$dir/ready.json" ] || { grep "VMM has ended" "$dir/ready.err"; echo "last lines of $tag:"; tail -c 3000 "$dir/serial.log"; }
}
# guard: the first call measures how long this Mac takes to touch 256 MB for the first time; a later call ends the session's
# script when that has become ten times slower (such Macs were lost, or gave figures far off), and marks the next rows.
guard() {
  local ms; ms=$("${HOSTBENCH:-./hostbench}" -t 256 2> /dev/null) || return 0
  if [ -z "${GUARD_BASE:-}" ]; then GUARD_BASE=$ms; echo "guard: 256 MB first touched in $ms ms"; return 0; fi
  if [ "$ms" -gt $((GUARD_BASE * 10)) ]; then
    echo "guard: 256 MB now take $ms ms against $GUARD_BASE at the start: this Mac is failing, the session stops here"
    exit 3
  fi
}
down() { "$B/direct-boot.sh" --stop "vm-$1" > /dev/null 2>&1; }
# beacon: from here on, once a second, what this script's programs are is pushed to vmm-logs/RUN-beacon by a process of its own, since the session's own log comes every 7 s:
# it shows what a Mac did in its last second. It ends with the script.
beacon() {
  local owner=$$
  ( cd "$GITHUB_WORKSPACE" || exit; f=$OUT/beacon.txt; export GIT_AUTHOR_NAME=uvm-ci GIT_AUTHOR_EMAIL=uvm-ci@users.noreply.github.com GIT_COMMITTER_NAME=uvm-ci GIT_COMMITTER_EMAIL=uvm-ci@users.noreply.github.com
    ( while kill -0 "$owner" 2> /dev/null; do { echo "-- $(date -u +%T)"; ps -axo pid,ppid,%cpu,time,command | awk '$3 > 4 || /uvm|hostfs|hostbase|base-spec|hdiutil|diskimage|fskit|vmm/ && !/awk|swift-frontend|Runner/' | sed 's/x-access-token:[^ ]*/(token)/g' | cut -c1-190; } >> "$f"; tail -400 "$f" > "$f.new" && mv "$f.new" "$f"; sleep 0.7; done ) &
    while kill -0 "$owner" 2> /dev/null; do
      b=$(git hash-object -w "$f" 2> /dev/null) && c=$(git commit-tree -m "$(date -u +%T)" "$(printf '100644 blob %s\tbeacon.txt\n' "$b" | git mktree)") &&
        perl -e 'alarm 10; exec @ARGV' git push -qf origin "$c:refs/heads/vmm-logs/$GITHUB_RUN_ID-beacon" > "$OUT/beacon.err" 2>&1; sleep 0.3
    done ) &
}
