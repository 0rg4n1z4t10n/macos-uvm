# Sourced by layers/mac/live's scripts, in $OUT. A VM gets several layers at once: those that this Mac doesn't have yet are made in it, then all are
# tested, so that a session needs few VM starts (GitHub's Macs get lost after 15 to 20). Sessions begin at 001, 011 and 021.
L=$GITHUB_WORKSPACE/layers S=$GITHUB_WORKSPACE/svc-src/vmm/recovery
mine=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$mine/vmm-src; . "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; GITHUB_WORKSPACE=$mine
export NET=1 LIMIT=100 CPUS=4 MEM=${MEM:-6G} UVM_LAYERS_CACHE=$OUT/cache
APP=/Volumes/uvmwork/layers/tools/app-install.sh BASEPATH=/usr/bin:/bin:/usr/sbin:/sbin
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
uc() { sudo python3 "$B/uvmctl.py" --vsock "vm-$VM" "$@"; }
# prepare: the VMM, the base and an empty work disk, once per Mac.
prepare() {
  [ -s uvmwork.img ] && return
  build || return 1
  cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || return 1
  sudo mdutil -a -i off > /dev/null 2>&1
  [ -s base/boot-uuid ] || "$B/mkbase.sh" base > mkbase.log 2>&1 || { tail -30 mkbase.log; return 1; }
  mkdir -p "$L/basics/files" && tar -C "$L/basics/files" -xf "$GITHUB_WORKSPACE/basics-built/basics.tar" || return 1
  disk making 8192 && mv making.img uvmwork.img || return 1
  echo "prepared after $SECONDS s"
}
# disk NAME SIZE_MB [VOLUME]: an empty HFS+ disk NAME.img.
disk() {
  local dev st name=${3:-$1}
  [ "$name" = making ] && name=uvmwork
  : > "$1.img"; mkfile -n "$2m" "$1.img"
  dev=$(limit 60 hdiutil attach -nomount -noverify -imagekey diskimage-class=CRawDiskImage "$1.img" | awk 'NR==1 {print $1}')
  [ -n "$dev" ] || return 1
  limit 90 diskutil quiet eraseDisk JHFS+ "$name" GPT "$dev"; st=$?
  limit 60 hdiutil detach "$dev" > /dev/null 2>&1 || limit 60 hdiutil detach -force "$dev" > /dev/null
  return $st
}
# services RECIPE...: the layer svc with Apple's services, from the recovery image, by the other stream's service-layer.py. Stays on this Mac.
services() {
  local dev vol st
  [ -s svc.img ] && return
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
size() { case $1 in basics) echo 64 ;; git) echo 256 ;; cc|rust|cocoapods|fastlane) echo 1024 ;; playwright) echo 2560 ;; clt) echo 5120 ;; chrome|vscode) echo 4096 ;; firefox) echo 1536 ;; *) echo 512 ;; esac; }
zig() { [ -x zig/ziglang/zig ] || { "$L/tools/fetch.sh" cc x86_64 && mkdir -p zig && unzip -qo "$L"/cc/files/ziglang-*.whl -d zig && chmod 755 zig/ziglang/zig; }; }
download() {
  [ "$1" = clt ] && { "$L/clt/copy.sh"; return; }
  "$L/tools/fetch.sh" "$1" x86_64 || return
  case $1 in
    macports) "$L/macports/files.sh" ;;
    playwright) zig && "$L/playwright/stubs.sh" "$PWD/zig/ziglang/zig" --have "$L/base/24H241-seen.txt" ;;
    firefox|chrome|vscode|zed) zig && "$L/tools/app-files.sh" "$1" "$PWD/zig/ziglang/zig" --have "$L/base/24H241-seen.txt" ;;
  esac
}
# start NAME LAYER...: a VM with those layers and an empty work disk; NEW is the list of those still to be made.
start() {
  VM=$1; shift
  local disks='' n=1 l; NEW=
  for l in "$@"; do
    if [ -s "$l.img" ]; then disks+="$OUT/$l.img:ro,"
    else
      case " basics " in *" $l "*) ;; *) download "$l" > "log/fetch-$l.log" 2>&1 || { tail -5 "log/fetch-$l.log"; echo "LAYER $l: download failed"; continue; } ;; esac
      disk "new-$l" "$(size "$l")" "$l" || { echo "LAYER $l: no disk"; continue; }
      disks+="$OUT/new-$l.img,"; NEW+=" $l"
    fi
    n=$((n + 1))
  done
  cp -c uvmwork.img "work-$VM.img" 2> /dev/null || cp uvmwork.img "work-$VM.img"
  DISKS="$disks$OUT/work-$VM.img" MORE_BOOT_ARGS="uvm.layers=$n" NETKEY=$KEY boot "$VM" "$B/uvm-start" "$OUT/base/disk.img" "vm-$VM"
  [ -s "vm-$VM/ready.json" ] || return 1
  tar -C "$GITHUB_WORKSPACE" --exclude '*/files' -cf - layers | uc exec -i --timeout 60 -- /usr/bin/tar -C /Volumes/uvmwork -xf -
}
stop() { down "$VM"; }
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
    vscode) in_layer vscode "$APP" vscode code-app VisualStudioCode.app/Contents/MacOS/Electron ;;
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
# test_layer TOOL [NOTE]: its test script in the running VM.
test_layer() {
  echo "== $1 ${2:-}"
  uc exec --timeout 900 -e UVM_STATE=/Volumes/uvmwork/state -e TMPDIR=/Volumes/uvmwork/tmp ${GUESTPATH:+-e "PATH=$GUESTPATH"} -w /Volumes/uvmwork -- /bin/bash -c \
    "mkdir -p \$TMPDIR; for e in /Volumes/*/env.sh; do [ -f \$e ] && . \$e; done; exec /bin/bash layers/$1/test.sh" 2>&1 | tee "log/test-$VM-$1.log" | cut -c1-400
}
# launchd: Apple's launchd takes over in the running VM, with the jobs of svc.
launchd() {
  uc exec --timeout 20 -- /bin/kill -USR1 1
  for _ in $(seq 40); do uc exec --timeout 20 -- /bin/bash -c 'launchctl list 2> /dev/null | grep -q trustd' && break; sleep 0.5; done
  uc exec --timeout 20 -- /bin/bash -c 'launchctl list | tr "\n" ";"' | cut -c1-600; echo
}
# round NAME LAYER...: makes the missing layers and tests each right after it is made; tests all of them if none is missing.
round() {
  local name=$1 l; shift; MADE= GUESTPATH=
  start "$name" "$@" || { echo "ROUND $name: the VM didn't start"; stop; return 1; }
  if [ -n "$NEW" ]; then
    GUESTPATH=$(for l in "$@"; do [ "$l" = svc ] || descriptor "$l" | python3 -c 'import json, sys; print(":".join("/Volumes/%s/%s" % (sys.argv[1], p) for p in json.load(sys.stdin)["path"]))' "$l"; done | tr '\n' ':')$BASEPATH
    for l in $NEW; do make_layer "$l" && test_layer "$l"; done
    for l in $MADE; do uc exec --timeout 60 -- /bin/bash -c "cd /; /bin/sync; /sbin/umount /Volumes/$l || /sbin/mount -ur /Volumes/$l" && mv "new-$l.img" "$l.img"; done
  else
    uc exec --timeout 20 -- /bin/bash -c 'echo "PATH $PATH"; mount | grep -c /Volumes/'
    case " $* " in *" svc "*) launchd ;; esac
    for l in "$@"; do [ "$l" = svc ] || test_layer "$l" "read-only${SVC:+, with $SVC}"; done
  fi
  stop
}
summary() { grep -H "^FAIL\|^DONE" log/test-*.log | sed 's/^log.test-//' | tee log/summary.txt; }
