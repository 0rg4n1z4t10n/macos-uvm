# Sourced by layers/mac/live's scripts, in $OUT: starts one VM with several layers and runs their tests in it.
L=$GITHUB_WORKSPACE/layers
mine=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$mine/vmm-src; . "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; GITHUB_WORKSPACE=$mine
export NET=1 LIMIT=100 CPUS=4 MEM=${MEM:-6G} UVM_LAYERS_CACHE=$OUT/cache
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
uc() { sudo python3 "$B/uvmctl.py" --vsock "vm-$VM" "$@"; }
# disk NAME SIZE_MB: an empty HFS+ disk NAME.img.
disk() {
  local dev
  rm -f "$1.img"; mkfile -n "$2m" "$1.img"
  dev=$(hdiutil attach -nomount -noverify -imagekey diskimage-class=CRawDiskImage "$1.img" | awk 'NR==1 {print $1}')
  diskutil quiet eraseDisk JHFS+ "$1" GPT "$dev"; local st=$?
  hdiutil detach "$dev" > /dev/null 2>&1 || hdiutil detach -force "$dev" > /dev/null
  return $st
}
# descriptor TOOL: the uvm-layer.json that `uvm build` makes from the recipe.
descriptor() {
  sed -n 's/^layer: *{\(.*\)}.*/\1/p' "$L/$1/uvm.yaml" | python3 -c '
import json, re, sys
t = sys.stdin.read(); d = {}
m = re.search(r"path: *\[([^]]*)\]", t); d["path"] = [x.strip() for x in m.group(1).split(",")] if m else []
m = re.search(r"order: *(\d+)", t)
if m: d["order"] = int(m.group(1))
print(json.dumps(d))'
}
# start NAME LAYER...: a VM with those layers (NAME.img, read-only unless given as NAME:rw) and an empty work disk.
start() {
  VM=$1; shift
  local disks= n=0 l
  for l in "$@"; do case $l in *:rw) disks+="$OUT/${l%:rw}.img," ;; *) disks+="$OUT/$l.img:ro," ;; esac; n=$((n + 1)); done
  cp -c uvmwork.img "work-$VM.img" 2> /dev/null || cp uvmwork.img "work-$VM.img"
  DISKS="$disks$OUT/work-$VM.img" MORE_BOOT_ARGS="uvm.layers=$((n + 1))" NETKEY=$KEY boot "$VM" "$B/uvm-start" "$OUT/base/disk.img" "vm-$VM"
  [ -s "vm-$VM/ready.json" ] || return 1
  tar -C "$GITHUB_WORKSPACE" --exclude '*/files' -cf - layers | uc exec -i --timeout 60 -- /usr/bin/tar -C /Volumes/uvmwork -xf -
}
stop() { down "$VM"; rm -f "work-$VM.img"; }
# make_layer TOOL SIZE_MB [with READY=1: its files are downloaded already]: what `uvm build` does with the recipe, in the running way of these scripts.
make_layer() {
  local tool=$1 t0=$SECONDS st
  case ${READY:+basics}$tool in basics*) ;; clt) "$L/clt/copy.sh" ;; *) "$L/tools/fetch.sh" "$tool" x86_64 ;; esac > "log/fetch-$tool.log" 2>&1 || { tail -5 "log/fetch-$tool.log"; echo "LAYER $tool: download failed"; return 1; }
  disk "$tool" "$2" || return 1
  start "make-$tool" "$tool:rw" || { stop; echo "LAYER $tool: the VM didn't start"; return 1; }
  tar -C "$L/$tool" -cf - files | uc exec -i --timeout 300 -- /usr/bin/tar -C "/Volumes/$tool" -xf -
  descriptor "$tool" | uc exec -i --timeout 20 -- /bin/bash -c "cat > /Volumes/$tool/uvm-layer.json"
  case $tool in
    cocoapods|fastlane) tar -C "$L/basics/files/x86_64/bin" -cf - . | uc exec -i --timeout 60 -- /bin/bash -c "mkdir -p /Volumes/$tool/make-bin && /usr/bin/tar -C /Volumes/$tool/make-bin -xf -"
      uc exec --timeout 60 -- /bin/bash -c "cd /Volumes/uvmwork/layers && cp -R cc/bin /Volumes/$tool/cc-bin && cp cc/stubs.sh /Volumes/$tool/ && cp cc/install.sh /Volumes/$tool/cc-install.sh"
      uc exec --timeout 1200 -e UVM_DATA=/Volumes/$tool -w "/Volumes/$tool" -- /bin/bash /Volumes/uvmwork/layers/tools/gems.sh "$tool" $([ "$tool" = cocoapods ] && echo pod || echo fastlane) ;;
    basics) uc exec --timeout 60 -- /bin/bash -c 'cd /Volumes/basics && cp -R files/x86_64/. . && rm -rf files' ;;
    *) uc exec --timeout 60 -- /bin/bash -c "cd /Volumes/uvmwork/layers/$tool; for f in bin stubs.sh setup.sh; do [ -e \$f ] && cp -R \$f /Volumes/$tool/; done; true"
      uc exec --timeout 1200 -e UVM_DATA=/Volumes/$tool -w "/Volumes/$tool" -- /bin/bash "/Volumes/uvmwork/layers/$tool/install.sh" ;;
  esac > "log/make-$tool.log" 2>&1; st=$?
  uc exec --timeout 60 -- /bin/bash -c "/bin/sync; /bin/df -k /Volumes/$tool | tail -1; /sbin/umount /Volumes/$tool" 2>&1 | tee -a "log/make-$tool.log" | awk -v t="$tool" '/Volumes/ {printf "LAYER %s: %d MB on disk\n", t, $3 / 1024}'
  stop
  [ $st = 0 ] && echo "LAYER $tool: made in $((SECONDS - t0)) s" || { echo "LAYER $tool: FAILED, status $st"; tail -25 "log/make-$tool.log"; return 1; }
}
# test_layer TOOL: its test script in the running VM.
test_layer() {
  echo "== $1"
  uc exec --timeout "${2:-900}" -e UVM_STATE=/Volumes/uvmwork/state -e TMPDIR=/Volumes/uvmwork/tmp -w /Volumes/uvmwork -- /bin/bash -c \
    "mkdir -p \$TMPDIR; for e in /Volumes/*/env.sh; do [ -f \$e ] && . \$e; done; exec /bin/bash layers/$1/test.sh" 2>&1 | tee "log/test-$1.log"
}
# tests LAYER...: one VM with those layers, and the test of each.
tests() {
  local name=$1 t; shift
  start "$name" "$@" || { echo "TESTS $name: the VM didn't start"; stop; return 1; }
  uc exec --timeout 30 -- /bin/bash -c 'mount | grep -c /Volumes/; echo $PATH; df -k /private/var /Volumes/uvmwork | tail -2'
  for t in "$@"; do test_layer "$t"; done
  stop
}
