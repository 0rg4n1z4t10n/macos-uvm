#!/bin/bash
# Prepare an Intel macOS runner: setup.sh qemu|uvm. Needs VMM (checkout of vmm/).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$PWD/work}; mkdir -p "$WORK"
for p in "$here"/../vmm-patches/*.patch; do [ -f "$p" ] && git -C "$VMM/.." apply "$p" && echo "applied $(basename "$p")"; done
sysctl -n machdep.cpu.brand_string hw.model kern.osproductversion hw.memsize hw.ncpu
git init -q "$WORK/osx-kvm" && top=$PWD; cd "$WORK/osx-kvm"
git fetch -q --depth 1 https://github.com/kholia/OSX-KVM.git "$OSXKVM_COMMIT" && git checkout -q FETCH_HEAD
cd "$top"
swiftc -O -o "$WORK/ocr" "$VMM/tools/ocr.swift" -framework Vision 2>/dev/null
case $1 in
  qemu)
    if [ -f qemu-cache/opt.tar ]; then
      sudo tar -C / -xf qemu-cache/opt.tar && echo /opt/local/bin >> "$GITHUB_PATH" && /opt/local/bin/qemu-system-x86_64 --version | head -1
    else
      "$VMM/ci/install-qemu.sh"
      mkdir -p qemu-cache && sudo tar -C / -cf qemu-cache/opt.tar opt/local/bin opt/local/lib opt/local/share/qemu opt/local/libexec opt/local/etc && sudo chown -R "$USER" qemu-cache
    fi ;;
  uvm) make -C "$VMM/hv" -j"$(sysctl -n hw.ncpu)" > "$WORK/make.log" 2>&1 || { grep -A3 error "$WORK/make.log" | head -60; exit 1; } ;;
esac
# the plain C agent, as old as this Xcode can target
for min in 10.6 10.9 10.13; do
  start=""; [ $min = 10.6 ] && start="$here/../agent/start-10.6.c -nostartfiles -Wl,-ld_classic,-no_new_main,-e,start"
  clang -arch x86_64 -mmacosx-version-min=$min -Os -Wall -Wunguarded-availability -o "$WORK/uvm-agent-$min" "$here/../agent/uvm-agent.c" $start 2> "$WORK/agent.err" &&
    otool -l "$WORK/uvm-agent-$min" | grep -A3 -E "LC_VERSION_MIN|LC_BUILD_VERSION|LC_MAIN|LC_UNIXTHREAD|DYLD_CHAINED|DYLD_INFO" | grep -E "cmd |version|minos|sdk" | tr -s ' \n' ' ' && echo "<- agent for $min"
  head -5 "$WORK/agent.err"
done
if [ "$(uname -m)" = x86_64 ]; then for min in 10.6 10.13; do echo "-- agent for $min"; python3 "$here/../agent/test.py" "$WORK/uvm-agent-$min" || true; done; fi
