# Sourced by live scripts, in $OUT: a VM on the firmware-free base (vmm/README.md) with Xcode's layer.
# VMM is the vmm/ folder of the VMM's checkout. Disks are maps of this Mac's files (vmm/hostbase), so nothing is copied.
X=${X:-$GITHUB_WORKSPACE/recovery-xcode} T=$X/tools B=$VMM/ci
ctl() { sudo python3 "$B/uvmctl.py" --vsock "$OUT/${VM:-vm}" "$@"; }
# g [-t SECONDS] SCRIPT: run it with bash in the VM
g() {
  local t=60; [ "$1" = -t ] && { t=$2; shift 2; }
  ctl exec --timeout "$t" -- /bin/bash -c "export HOME=/var/root PATH=/usr/bin:/bin:/usr/sbin:/sbin; $1" < /dev/null
}
put() { local f; for f in "$@"; do ctl put -m 755 "$f" "/tmp/${f##*/}"; done; }
down() { sudo VMM_CORE="$VMM/hv/build/uvm-vmm-core" "$B/direct-boot.sh" --stop "$OUT/${VM:-vm}"; }
savelogs() { local n=${VM:-vm} f; for f in serial.log vmm.err; do sudo tail -c 200000 "$n/$f" > "log/$1-$f" 2> /dev/null; done; }

# up ROOTDIR [DISK[:ro]...]: start the VM and wait for its agent. A start that shows no life in LIMIT seconds is
# stopped and tried once more. Env: MEM (7G: with 9 a Mac with 14 runs short, and GitHub's then falls silent), CPUS, EXTRA_ARGS (for the kernel), LAZY (1: UVM_VMM_LAZY_TIMER, timers that stay set), PROF (a file for a profile of the guest, vmm/tools/kprof.py reads it), SET=product (the product's shorter list of
# drivers in place of all of them).
up() {
  local root=$1 try; shift
  mkdir -p log
  for try in 1 2; do
    once "$root" "$@" && return
    savelogs "failed-start-$(date +%H%M%S)"; tail -5 "${VM:-vm}/start.log"; down
  done
  return 1
}
once() {
  local root=$1 d=${VM:-vm} w drivers=(UVM_VMM_KEXTS= UVM_VMM_LINKEDIT=); shift
  [ "${SET:-}" = product ] && drivers=(SET=product)
  mkdir -p "$d/vsock"; sudo rm -f "$d/ready.json" "$d"/vsock/00000002.*
  sudo python3 "$B/uvmctl.py" --vsock "$d" wait-ready --t0 "$d/t0" --timeout "${LIMIT:-60}" -- /bin/sh -c true > "$d/ready.json" 2> "$d/ready.err" & w=$!
  for _ in $(seq 100); do [ -S "$d/vsock/00000002.00001b9f" ] && break; sleep 0.05; done
  python3 -c 'import time; print(time.time())' > "$d/t0"
  sudo env UVM_VMM_READ_NOW="${READ_NOW:-128}" VMM_CORE="$VMM/hv/build/uvm-vmm-core" MEM="${MEM:-7G}" CPUS="${CPUS:-4}" DISKS="$*" "${drivers[@]}" ${BOOT_ARGS:+BOOT_ARGS="$BOOT_ARGS"} \
    UVM_VMM_LAZY_TIMER="${LAZY:-0}" ${PROF:+UVM_VMM_PROF="$PROF" UVM_VMM_PROF_US=2000 UVM_VMM_PROF_SLICE_MS=1000} \
    MORE_BOOT_ARGS="${EXTRA_ARGS:-} uvm.net=0 uvm.layers=$(tr ' ' '\n' <<< "$*" | grep -c "[.]map")" \
    "$B/direct-boot.sh" "$root/disk.map" "$d" > "$d/start.log" 2>&1 || { sudo kill $w; return 1; }
  wait $w; python3 - "$d/ready.json" <<'P'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
if len(rows) < 2:
    sys.exit("no answer from the VM")
print("VM ready at %.2f s, first command done at %.2f s" % (rows[0]["t"], rows[1]["t"]))
P
}

# tolaunchd: Apple's launchd takes over as process 1, with the jobs in the image
tolaunchd() {
  local t=$SECONDS
  g "kill -USR1 1"
  for _ in $(seq 60); do g -t 10 "launchctl print system > /dev/null 2>&1" 2> /dev/null && break; sleep 0.5; done
  g "launchctl list | wc -l" && echo "launchd up after about $((SECONDS - t)) s"
}

# simvm: the VM from the boot disk BOOT (all) with Xcode's layer (and the layer SYSLIB for
# /System/Library, if set; IOSDISK: another disk with iOS than this Mac's own), launchd and the disks, unless it already runs
simvm() {
  g -t 10 "[ -d /uvm/Xcode.app/Contents ] && [ -d /uvm/runtime/Library ]" > /dev/null 2>&1 && return
  down > /dev/null 2>&1
  up "${BOOT:-all}" ${SYSLIB:+"$SYSLIB/disk.map:ro"} xcode/disk.map:ro "${IOSDISK:-$("$T/runtimedisk.sh")}:ro" work.dmg || return
  put "$X/guest/mounts.sh" "$X/guest/setup.sh" && g /tmp/mounts.sh || return
  tolaunchd || return
  local t=$SECONDS; g -t 120 /tmp/setup.sh || return; echo "set up in $((SECONDS - t)) s"
}
# u [-t SECONDS] COMMAND: as g, but as the user runner, like on a Mac (guest/user.sh)
u() {
  local t=60; [ "$1" = -t ] && { t=$2; shift 2; }
  g -t 5 "[ -x /tmp/user.sh ]" 2> /dev/null || {
    [ -s uvm-adduser ] || { git -C "$VMM/.." fetch -q --depth 1 origin "$ADDUSER" && git -C "$VMM/.." show "$ADDUSER:vmm/recovery/services/accounts/uvm-adduser" > uvm-adduser; }
    put "$X"/guest/*.sh uvm-adduser; g -t 200 /tmp/user.sh || return
  }
  ctl exec --timeout "$t" -- /bin/bash /tmp/user.sh "$1" < /dev/null
}
# iosoff FILE: iOS in the VM starts without the services named in FILE, one a line (after user.sh)
iosoff() {
  g "for d in /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*; do t=/private/var/tmp/com.apple.CoreSimulator.SimDevice.\${d##*/}; mkdir -p \$t; f=\$t/disabled.plist; { echo '<plist version=\"1.0\"><dict>'; for s in $(tr '\n' ' ' < "$1"); do echo \"<key>\$s</key><true/>\"; done; echo '</dict></plist>'; } > \$f; plutil -lint \$f; chown -R 501:20 \$t; done"
}
offlist() { cat "$T/ios-off.txt" "$T/ios-off-more.txt" | grep -E -f - log/ios-jobs.txt | grep -vE 'testmanager|instruments|UIKitApplication|\.(dmd|geod|navd|nanoregistry[a-z]*)$'; }
ADDUSER=d0208780ce329a17a05ec943d3f2491c0325df95
newer() { put "$X"/guest/*.sh && g "mkdir -p /uvm/bin; mv /tmp/*.sh /uvm/bin/"; }
