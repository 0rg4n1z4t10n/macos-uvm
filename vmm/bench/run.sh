#!/bin/bash
# One block of the benchmark on this Mac: run.sh BLOCK, in $OUT. Rows go to log/bench.txt, and to the branch
# vmm-logs/<run>-<set>-<block>-bench after each start, when GITHUB_TOKEN is set.
# Env: OUT, GITHUB_WORKSPACE. On Linux it uses standin/ in place of the images and the VMM.
set -uo pipefail
block=$1
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
here=$W/vmm/bench images=$W/vmm/bench/images.sh trial=$B/agenttrial.sh
[ "$(uname)" = Linux ] && images=$here/standin/images.sh trial=$here/standin/trial.py && export VMM_CORE=$here/standin/uvm-vmm-core
mkdir -p "$OUT/log"; cd "$OUT" || exit 1
export OUT NET=1 LIMIT=100 LOGDIR=$OUT/log
token=${GITHUB_TOKEN:-}; unset GITHUB_TOKEN
url=${BENCH_URL:-https://x-access-token:$token@github.com/${GITHUB_REPOSITORY:-}}
series=$(sed -n 's/^set=\([a-z0-9.]*\).*/\1/p' "${BENCH_START:-$here/start}")

push() {
  [ -n "$token" ] || return 0
  local t; t=$(mktemp -d); cp -R log/. "$t/"
  ( cd "$t" && git init -q && git add -A &&
    git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "$series $block at $(date -u +%T)" &&
    perl -e 'alarm 60; exec @ARGV' git push -qf "$url" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-$series-$block-bench" ) > push.log 2>&1 ||
    sed "s|$token|TOKEN|g" push.log
  rm -rf "$t"
}
host() { ./hostbench "$1" | tee -a log/host.txt | sed -n 's/^hostbench: first touch 1 GiB \([0-9]*\) ms, memset 1 GiB \([0-9]*\) ms, 300M multiply-adds \([0-9]*\) ms, read [0-9]* MB uncached \([0-9]*\) ms.*/HOST \1 \2 \3 \4/p' >> log/bench.txt; }
clone() { cp -c "$1" "$2" 2> /dev/null || cp "$1" "$2"; cat "$2" > /dev/null; }

# start TAG direct|firmware IMAGE VAR=VALUE...: a fresh copy of the image, in memory as far as the Mac keeps it there, and one start.
start() {
  local tag=$1 way=$2 image=$3 key=""; shift 3
  [[ " $* " = *" NETKEY=1 "* ]] && key=$KEY
  if [ "$way" = direct ]; then
    local dir=$OUT/vm-$tag
    mkdir -p "$dir"; clone "image-$image/disk.img" "$dir/disk.img"
    cp "image-$image/boot-uuid" "$dir/"; cp "kernel${key:+-net}.kc" "$dir/boot.kc"; touch "$dir/boot.kc"
    boot "$tag" env "$@" NETKEY= "$B/direct-boot.sh" "$dir/disk.img" "$dir"
    down "$tag"; sudo rm -rf "$OUT/vm-$tag"
  else
    VMDIR=$OUT/vm "$B/vm-down.sh" > /dev/null 2>&1; mkdir -p vm
    [ -e vm/BaseSystem.cdr ] || ln BaseSystem.cdr vm/
    rm -f vm/uvmrec.cdr; clone "image-$image/disk.img" vm/uvmrec.cdr
    "$trial" "$tag" BOOT_TIMEOUT=200 "$@" NETKEY="$key"
    cp vm/vmm.err "log/vmm-$tag.err" 2> /dev/null
    VMDIR=$OUT/vm "$B/vm-down.sh" > /dev/null 2>&1
  fi
}

"$here/bench.py" block "$block" > plan.txt || exit 1
{ echo "BLOCK $series $block $(sysctl -n machdep.cpu.brand_string 2> /dev/null | tr -s ' ' _) macOS $(sw_vers -buildVersion 2> /dev/null) $(git -C "$W" rev-parse --short HEAD)"; } > log/bench.txt
push
# shellcheck disable=SC2046
"$images" $(cut -d' ' -f4 plan.txt | sort -u) > log/images.txt 2>&1 || { tail -40 log/images.txt; push; exit 1; }
if grep -q ' firmware ' plan.txt; then "$B/get-bins.sh" || exit 1; export FW=$OUT/bins OSXKVM=$OUT/bins/oc; fi
some=$(echo image-*/disk.img | cut -d' ' -f1)
host "$some"
while read -r line <&3; do
  eval "set -- $line"
  pos=$1 config=$2; shift 2
  tag=$pos-${config//:/-}
  echo "== $(date -u +%T) $tag: $*"
  start "$tag" "$@" 2>&1 < /dev/null | tee "log/start-$tag.txt"
  "$here/bench.py" row "$block" "$pos" "$config" < "log/start-$tag.txt" >> log/bench.txt
  tail -1 log/bench.txt; push
  if pgrep -f uvm-vmm-core > /dev/null; then echo "the VM of $tag doesn't stop: this block needs another Mac"; exit 1; fi
done 3< plan.txt
host "$some"
echo DONE >> log/bench.txt; push
