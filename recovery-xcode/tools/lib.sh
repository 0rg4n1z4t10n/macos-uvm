# Sourced by live scripts, in $OUT: a VM on the firmware-free base (vmm/README.md) with Xcode's layer.
# VMM is the vmm/ folder of the VMM's checkout. Disks are maps of this Mac's files (vmm/hostbase), so nothing is copied.
X=${X:-$GITHUB_WORKSPACE/recovery-xcode} T=$X/tools B=$VMM/ci
# direct-boot.sh puts extra disks in slots 8 and up, but the VMM's table of interrupts ends at slot 8, and a disk
# behind that never starts. Without a network card slots 4 to 6 are free.
[ -f "$B/direct-boot-x.sh" ] || { sed 's/-s $slot,virtio-blk,/-s $slot,"${EXTRADEV:-virtio-blk}",/; s/^slot=8;/slot=${SLOT0:-4};/' "$B/direct-boot.sh" > "$B/direct-boot-x.sh"; chmod +x "$B/direct-boot-x.sh"; }
ctl() { sudo python3 "$B/uvmctl.py" --vsock "$OUT/${VM:-vm}" "$@"; }
# g [-t SECONDS] SCRIPT: run it with bash in the VM
g() {
  local t=60; [ "$1" = -t ] && { t=$2; shift 2; }
  ctl exec --timeout "$t" -- /bin/bash -c "export HOME=/var/root PATH=/usr/bin:/bin:/usr/sbin:/sbin; $1" < /dev/null
}
put() { local f; for f in "$@"; do ctl put -m 755 "$f" "/tmp/${f##*/}"; done; }
down() { sudo VMM_CORE="$VMM/hv/build/uvm-vmm-core" "$B/direct-boot.sh" --stop "$OUT/${VM:-vm}"; }
savelogs() { local n=${VM:-vm} f; for f in serial.log vmm.err; do sudo tail -c 200000 "$n/$f" > "log/$1-$f" 2> /dev/null; done; }

# up ROOTDIR [DISK[,ro]...]: start the VM and wait for its agent. A start that shows no life in LIMIT seconds is
# stopped and tried once more. Env: MEM (9G), CPUS, BOOTARGS (added to the defaults).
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
  local root=$1 d=${VM:-vm} w; shift
  mkdir -p "$d/vsock"; sudo rm -f "$d/ready.json" "$d"/vsock/00000002.*
  sudo python3 "$B/uvmctl.py" --vsock "$d" wait-ready --t0 "$d/t0" --timeout "${LIMIT:-60}" -- /bin/sh -c true > "$d/ready.json" 2> "$d/ready.err" & w=$!
  for _ in $(seq 100); do [ -S "$d/vsock/00000002.00001b9f" ] && break; sleep 0.05; done
  python3 -c 'import time; print(time.time())' > "$d/t0"
  sudo env VMM_CORE="$VMM/hv/build/uvm-vmm-core" MEM="${MEM:-9G}" CPUS="${CPUS:-4}" DISKS="$*" ${ENVS:-} \
    BOOT_ARGS="${KARGS-serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1} ${BOOTARGS-uvm.net=0 uvm.disks=0}" \
    "$B/direct-boot-x.sh" "$root/disk.map" "$d" > "$d/start.log" 2>&1 || { sudo kill $w; return 1; }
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

# simvm: the VM with Xcode's layer, launchd and the disks, unless it already runs
simvm() {
  g -t 10 "[ -d /uvm/Xcode.app/Contents ]" > /dev/null 2>&1 && return
  down > /dev/null 2>&1
  up all xcode/disk.map "$("$T/runtimedisk.sh"),ro" work.dmg || return
  tolaunchd || return
  local t=$SECONDS; g -t 120 /usr/local/uvm/setup.sh; echo "set up in $((SECONDS - t)) s"
}
newer() { put "$X"/guest/*.sh && g "mkdir -p /uvm/bin; mv /tmp/*.sh /uvm/bin/"; }
