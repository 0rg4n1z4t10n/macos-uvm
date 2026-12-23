#!/bin/bash
# Prepare an Intel macOS runner: setup.sh qemu|uvm. Needs VMM (checkout of vmm/).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$PWD/work}; mkdir -p "$WORK"
sysctl -n machdep.cpu.brand_string hw.model kern.osproductversion hw.memsize hw.ncpu
git init -q "$WORK/osx-kvm" && cd "$WORK/osx-kvm"
git fetch -q --depth 1 https://github.com/kholia/OSX-KVM.git "$OSXKVM_COMMIT" && git checkout -q FETCH_HEAD
swiftc -O -o "$WORK/ocr" "$VMM/tools/ocr.swift" -framework Vision 2>/dev/null
case $1 in
  qemu) "$VMM/ci/install-qemu.sh" ;;
  uvm) make -C "$VMM/hv" -j"$(sysctl -n hw.ncpu)" > "$WORK/make.log" 2>&1 || { grep -A3 error "$WORK/make.log" | head -60; exit 1; } ;;
esac
