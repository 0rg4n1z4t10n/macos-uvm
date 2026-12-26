# Sourced by layers/mac/live's scripts, in $OUT. A VM gets several layers at once: those that this Mac doesn't have yet are made in it, then all are
# tested, so that a session needs few VM starts (GitHub's Macs get lost after 15 to 20). Sessions begin at 021 and 031.
L=$GITHUB_WORKSPACE/layers S=$GITHUB_WORKSPACE/svc-src/vmm/recovery
mine=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$mine/vmm-src; . "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; GITHUB_WORKSPACE=$mine
export NET=1 LIMIT=100 CPUS=4 MEM=${MEM:-6G} UVM_LAYERS_CACHE=$OUT/cache
APP=/Volumes/uvmwork/layers/tools/app-install.sh BASEPATH=/usr/bin:/bin:/usr/sbin:/sbin
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
uc() { sudo python3 "$B/uvmctl.py" --vsock "vm-$VM" "$@"; }
# prepare [LAYER...]: the VMM, the base, the empty disks (disks.sh made them on Linux) and the LAYERs' downloads, once per Mac.
prepare() {
  local l
  case " $* " in *" playwright "*|*" firefox "*|*" chrome "*|*" vscode "*|*" zed "*|*" java "*) zig || return 1 ;; esac
  for l in "$@"; do [ -s "$l.img" ] || [ -e "fetched-$l" ] || { download "$l" > "log/fetch-$l.log" 2>&1 && : > "fetched-$l"; } & done
  if [ ! -s base/boot-uuid ]; then
    mkdir -p "$W/vmm/hostbase/build" && : > "$W/vmm/hostbase/build/no-sums"
    sudo mdutil -a -i off > /dev/null 2>&1
    build || return 1
    cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || return 1
    CACHE_HASHES=code WARMLIST=0 "$B/mkbase.sh" base > mkbase.log 2>&1 || { tail -30 mkbase.log; return 1; }
    mkdir -p disks "$L/basics/files" && tar -C "$L/basics/files" -xf "$GITHUB_WORKSPACE/basics-built/basics.tar" && tar -C disks -xzf "$GITHUB_WORKSPACE/basics-built/disks.tar.gz" || return 1
    echo "base and disks after $SECONDS s"
  fi
  wait; echo "prepared after $SECONDS s"
}
# services RECIPE...: the layer svc with Apple's services, from the recovery image, by the other stream's service-layer.py. Stays on this Mac.
services() {
  local dev vol st
  [ -s svc.img ] && return
  sudo rm -rf svc svc.dmg; cp -R "$GITHUB_WORKSPACE"/vmm/recovery/services/. "$S/services/"
  dev=$(limit 60 hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage base/BaseSystem.cdr | awk 'NR==1 {print $1}')
  vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
  mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" mnt && python3 "$S/service-layer.py" "$PWD/mnt" svc "$@" > log/services.txt; st=$?
  sudo umount mnt; limit 60 hdiutil detach "$dev" > /dev/null
  [ $st = 0 ] && limit 120 hdiutil create -quiet -ov -srcfolder svc -fs HFS+ -volname svc -layout GPTSPUD -format UDRW svc.dmg && mv svc.dmg svc.img
}
# descriptor TOOL: the uvm-layer.json that `uvm build` makes from the recipe.
descriptor() {
  python3 - "$L/$1/uvm.yaml" <<'P'
import json, re, sys
t = re.search(r"^layer: *\{(.*)\}", open(sys.argv[1]).read(), re.M).group(1)
m = re.search(r"path: *\[([^]]*)\]", t); d = {"path": [x.strip() for x in m.group(1).split(",")] if m else []}
m = re.search(r"order: *(\d+)", t)
if m: d["order"] = int(m.group(1))
print(json.dumps(d))
P
}
zig() { [ -x zig/ziglang/zig ] || { "$L/tools/fetch.sh" cc x86_64 && mkdir -p zig && unzip -qo "$L"/cc/files/ziglang-*.whl -d zig && chmod 755 zig/ziglang/zig; }; }
download() {
  [ "$1" = clt ] && { "$L/clt/copy.sh"; return; }
  "$L/tools/fetch.sh" "$1" x86_64 || return
  case $1 in
    macports) "$L/macports/files.sh" ;;
    java) zig && "$L/tools/layer-stubs.sh" java "$PWD/zig/ziglang/zig" --have "$L/base/24H241-libraries.txt" ;;
    playwright) zig && "$L/playwright/stubs.sh" "$PWD/zig/ziglang/zig" --have "$L/base/24H241-libraries.txt" ;;
    firefox|chrome|vscode|zed) zig && "$L/tools/app-files.sh" "$1" "$PWD/zig/ziglang/zig" --have "$L/base/24H241-libraries.txt" ;;
  esac
}
# start NAME LAYER...: a VM with those layers and an empty work disk; NEW is the list of those still to be made.
start() {
  VM=$1; shift
  local disks='' n=1 l; NEW=
  for l in "$@"; do
    if [ -s "$l.img" ]; then disks+="$OUT/$l.img:ro,"
    else
      [ "$l" = basics ] || [ -e "fetched-$l" ] || download "$l" > "log/fetch-$l.log" 2>&1 || { tail -5 "log/fetch-$l.log"; echo "LAYER $l: download failed"; continue; }
      cp -c "disks/$l.img" "new-$l.img" || { echo "LAYER $l: no disk"; continue; }
      disks+="$OUT/new-$l.img,"; NEW+=" $l"
    fi
    n=$((n + 1))
  done
  cp -c disks/uvmwork.img "work-$VM.img" || return 1
  DISKS="$disks$OUT/work-$VM.img" MORE_BOOT_ARGS="uvm.layers=$n ${BOOT_EXTRA:-}" NETKEY=$KEY boot "$VM" "$B/uvm-start" "$OUT/base/disk.img" "vm-$VM"
  [ -s "vm-$VM/ready.json" ] || { cat "vm-$VM/vmm.err"; return 1; }
  uc exec --timeout 20 -- /bin/bash -c 'for l; do [ -d "/Volumes/$l" ] || echo "NOT MOUNTED: $l"; done; mount | grep /Volumes/; cat /var/run/uvm-disks.log 2> /dev/null | tail -5' - "$@" uvmwork | tee "log/mounts-$VM.txt" | grep "NOT MOUNTED" && { cat "log/mounts-$VM.txt"; return 1; }
  tar -C "$GITHUB_WORKSPACE" --exclude '*/files' -cf - layers | uc exec -i --timeout 60 -- /usr/bin/tar -C /Volumes/uvmwork -xf -
}
stop() { down "$VM"; }
# inside SCRIPT [LINES]: a shell script in the running VM, on the work disk, with the settings of all layers.
inside() {
  uc exec --timeout 420 -w /Volumes/uvmwork -- /bin/bash -c "export HOME=/Volumes/uvmwork/home W=/Volumes/uvmwork/layers/mac/probe/watch.sh; mkdir -p \$HOME s; for e in /Volumes/*/env.sh; do [ -f \$e ] && . \$e; done; cd s; $1" 2>&1 | cut -c1-420 | head -"${2:-120}"
}
# have LAYER...: makes those that this Mac doesn't have yet, without their tests.
have() {
  local l missing=
  for l in "$@"; do [ -s "$l.img" ] || missing=1; done
  [ -z "$missing" ] || NOTEST=1 round make "$@"
}
# serve NAME RECIPE LAYER...: a VM with LAYERs and Apple's services of RECIPE, its launchd running.
serve() {
  local name=$1 r=$2; shift 2
  [ "${SERVED:-}" = "$r" ] || { rm -rf svc svc.img svc.dmg; services "$r" || return; SERVED=$r; }
  start "$name" "$@" svc || { stop; return 1; }
  local t=$SECONDS; launchd; echo "services $r: up after $((SECONDS - t)) s"
}
into() { tar -C "$1" -cf - "$2" | uc exec -i --timeout 300 -- /bin/bash -c "mkdir -p '$3' && exec /usr/bin/tar -C '$3' -xf -"; }
in_layer() { uc exec --timeout 1200 -e "UVM_DATA=/Volumes/$1" -e "PATH=$BASEPATH" -w "/Volumes/$1" -- /bin/bash "${@:2}"; }
# recipe TOOL: what `uvm build` does with it.
recipe() {
  local tool=$1 v=/Volumes/$1
  into "$L/$tool" files "$v" || return
  descriptor "$tool" | uc exec -i --timeout 20 -- /bin/bash -c "cat > $v/uvm-layer.json" || return
  case $tool in
    cocoapods|fastlane) into "$L/basics/files/x86_64/bin" . "$v/make-bin" &&
      in_layer "$tool" -c 'cd /Volumes/uvmwork/layers/cc && cp -R bin $UVM_DATA/cc-bin && cp stubs.sh $UVM_DATA/ && cp install.sh $UVM_DATA/cc-install.sh' &&
      in_layer "$tool" /Volumes/uvmwork/layers/tools/gems.sh "$tool" "$(if [ "$tool" = cocoapods ]; then echo pod; else echo fastlane; fi)" ;;
    firefox) in_layer firefox "$APP" firefox firefox Firefox.app/Contents/MacOS/firefox ;;
    chrome) in_layer chrome "$APP" chrome chrome "GoogleChrome.app/Contents/MacOS/Google Chrome" ;;
    vscode) in_layer vscode "$APP" vscode code-app VisualStudioCode.app/Contents/MacOS/Code ;;
    zed) in_layer zed "$APP" zed zed Zed.app/Contents/MacOS/zed ;;
    basics) in_layer basics -c 'cp -R files/x86_64/. . && mv files /Volumes/uvmwork/basics-files' ;;
    *) in_layer "$tool" -c "for f in bin stubs.sh setup.sh; do [ -e /Volumes/uvmwork/layers/$tool/\$f ] && cp -R /Volumes/uvmwork/layers/$tool/\$f .; done; exec /bin/bash /Volumes/uvmwork/layers/$tool/install.sh" ;;
  esac
}
# make_layer TOOL, in the running VM.
make_layer() {
  local tool=$1 t0=$SECONDS st
  recipe "$tool" > "log/make-$tool.log" 2>&1; st=$?
  uc exec --timeout 60 -- /bin/bash -c "/bin/sync; /bin/df -k /Volumes/$tool | tail -1" 2>&1 | awk -v t="$tool" '/Volumes/ {printf "LAYER %s: %d MB on disk\n", t, $3 / 1024}'
  if [ $st = 0 ]; then echo "LAYER $tool: made in $((SECONDS - t0)) s"; MADE+=" $tool"; else echo "LAYER $tool: FAILED, status $st"; tail -25 "log/make-$tool.log" | cut -c1-300; return 1; fi
}
# test_layer TOOL [NOTE]: its test script in the running VM, with the settings of all layers but WITHOUT.
test_layer() {
  echo "== $1 ${2:-}"
  uc exec --timeout 900 -e UVM_STATE=/Volumes/uvmwork/state -e TMPDIR=/Volumes/uvmwork/tmp ${GUESTPATH:+-e "PATH=$GUESTPATH"} ${MOZ_CRASHREPORTER_DISABLE:+-e "MOZ_CRASHREPORTER_DISABLE=1"} -w /Volumes/uvmwork -- /bin/bash -c \
    "mkdir -p \$TMPDIR; for e in /Volumes/*/env.sh; do [ -f \$e ] && . \$e; done; unset ${WITHOUT:-UVM_NONE}; exec /bin/bash layers/$1/test.sh" 2>&1 | tee "log/test-$VM-$1.log" | cut -c1-400
}
# launchd: Apple's launchd takes over in the running VM, with the jobs of svc.
launchd() {
  uc exec --timeout 20 -- /bin/kill -USR1 1
  for _ in $(seq 40); do uc exec --timeout 20 -- /bin/bash -c 'launchctl list 2> /dev/null | grep -q trustd' 2> /dev/null && break; sleep 0.5; done
  uc exec --timeout 20 -- /bin/bash -c 'launchctl list | tr "\n" ";"' | cut -c1-600; echo
}
# round NAME LAYER... [with ALSO=LAYERS, NOTEST=1 to make the layers only]: makes the missing layers and tests each right after it is made, then those in ALSO; tests all of them if none is missing.
round() {
  local name=$1 l; shift; MADE= GUESTPATH=
  start "$name" "$@" || { echo "ROUND $name: the VM didn't start"; stop; return 1; }
  if [ -n "$NEW" ]; then
    GUESTPATH=$(for l in "$@"; do [ "$l" = svc ] || descriptor "$l" | python3 -c 'import json, sys; print(":".join("/Volumes/%s/%s" % (sys.argv[1], p) for p in json.load(sys.stdin)["path"]))' "$l"; done | tr '\n' ':')$BASEPATH
    for l in $NEW; do make_layer "$l" && [ -z "${NOTEST:-}" ] && test_layer "$l"; done
    for l in ${ALSO:-}; do test_layer "$l" "with $*"; done
    for l in $MADE; do uc exec --timeout 60 -- /bin/bash -c "cd /; /bin/sync; /sbin/umount /Volumes/$l || /sbin/mount -ur /Volumes/$l" && mv "new-$l.img" "$l.img"; done
  else
    uc exec --timeout 20 -- /bin/bash -c 'echo "PATH $PATH"; mount | grep -c /Volumes/'
    case " $* " in *" svc "*) launchd ;; esac
    for l in "$@"; do [ "$l" = svc ] || test_layer "$l" "read-only${SVC:+, with $SVC}"; done
  fi
  stop
}
summary() { grep -H "^FAIL\|^DONE" log/test-*.log | sed 's/^log.test-//' | tee log/summary.txt; }
