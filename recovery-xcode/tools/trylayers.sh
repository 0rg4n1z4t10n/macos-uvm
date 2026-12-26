#!/bin/bash
# trylayers.sh [LAYER...]: on an Intel Mac with Xcode 16.4 and the iOS 18.5 runtime, make the three layers of layers/ (or those named),
# start a VM with each and run one check in it: a Swift program compiled and run; the test app built for iPhone; its unit tests.
# Env: VMM (the vmm/ folder of the VMM's checkout, built), OUT (a work folder with about 10 GB free, 30 for simulator), RUNTIME, COPY
# (layers/host.sh, tools/mklayer.sh). Uses sudo. Only one VM can run at a time:
# in a live session source lib.sh and stop the session's own first, `down; VMM=$VMM "$T/trylayers.sh"`.
set -uo pipefail
: "${VMM:?the vmm/ folder of the VMM}" "${OUT:?a work folder}"
X=$(cd "$(dirname "$0")/.." && pwd); export VMM OUT X
mkdir -p "$OUT/log"; cd "$OUT" || exit 1
. "$X/tools/lib.sh"
export VM=layervm
make -s -C "$VMM/guest" > guest.log 2>&1 || { tail guest.log; exit 1; }
make -s -C "$VMM/hostbase" && "$T/recovery.sh" || exit 1

ready() {
  local t=$SECONDS
  for _ in $(seq 60); do
    g -t 180 /Volumes/uvmbuild/guest/ready.sh > "log/ready-$1.txt" 2>&1 && { echo "ready in $((SECONDS - t)) s"; return; }
    grep -q "a disk is missing" "log/ready-$1.txt" && break
    sleep 0.5
  done
  tail -20 "log/ready-$1.txt"; return 1
}
check_compile() {
  put "$X/guest/trycompile.sh" && g -t 300 /tmp/trycompile.sh
}
check_build() {
  ready build || return
  tar -C "$X/app" -cf app.tar . && ctl put app.tar /uvm/app.tar && g "mkdir -p /uvm/app && tar -C /uvm/app -xf /uvm/app.tar" || return
  g -t 1800 "/Volumes/uvmbuild/guest/app.sh device"
}
check_simulator() {
  local s=/Volumes/uvmbuild/guest
  ready simulator && g -t 1200 "$s/user.sh '$s/app.sh sim'" || return
  g -t 1300 "$s/user.sh 'WAIT=1200 $s/simboot.sh'" > log/simboot.txt; grep -E "^boot" log/simboot.txt
  g -t 700 "$s/settle.sh"
  local t rc=0
  for t in test uitest; do g -t 1000 "$s/user.sh '$s/app.sh $t'" || rc=1; ctl get "/uvm/work/$t.log" "log/$t-layer.log"; done
  # iOS says there why it ended a program
  [ $rc = 0 ] || g -t 100 "$s/user.sh '$s/simlog.sh'" > log/simlog-layer.txt 2>&1
  return $rc
}
one() {
  local t=$SECONDS disks work RUN
  "$T/mklayer.sh" "$1" > "log/make-$1.txt" 2>&1 || { tail -20 "log/make-$1.txt"; return 1; }
  echo "$1 made in $((SECONDS - t)) s"
  down > /dev/null 2>&1
  . "layers/$1.vm"; export MEM CPUS
  read -r -a disks <<< "$DISKS"
  if [ -n "$RUN" ]; then
    t=$SECONDS; up "$BASE" "${disks[@]}" "$WORK" && ready "$1-run" && g -t 1500 "$RUN" || return
    down > /dev/null 2>&1; echo "$1's run step took $((SECONDS - t)) s"
  fi
  work=layers/$1-vm.img; rm -f "$work"; cp -c "$WORK" "$work" 2> /dev/null || cp "$WORK" "$work" || return
  up "$BASE" "${disks[@]}" "$work" || return
  "check_$1"
}
[ $# -gt 0 ] || set -- compile build simulator
failed=0
for l in "$@"; do
  echo "== $l"
  if one "$l"; then echo "$l: passed"; else echo "$l: FAILED"; failed=1; fi
  savelogs "layer-$l"; down > /dev/null 2>&1; rm -f "layers/$l-vm.img"
done
exit $failed
