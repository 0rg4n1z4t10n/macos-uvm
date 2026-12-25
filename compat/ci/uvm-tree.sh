#!/bin/bash
# uvm-tree.sh DIR: uvm with compat/uvm-patches in DIR/uvm-src, with the vmm/ of compat/uvm-vmm-ref and compat/uvm-vmm-patches; again from clean files if it is there.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); mkdir -p "$1"; src=$(cd "$1" && pwd)/uvm-src repo=https://github.com/0rg4n1z4t10n/macos-uvm.git
if [ ! -d "$src" ]; then
  git init -q "$src.new" && cd "$src.new" && git fetch -q --depth 1 $repo "$(cat "$here/uvm-ref")" && git checkout -q FETCH_HEAD
  git fetch -q --depth 1 $repo "$(cat "$here/uvm-vmm-ref")" && rm -rf vmm && git checkout -q FETCH_HEAD -- vmm && cd .. && mv "$src.new" "$src"
fi
cd "$src" && git checkout -q -f . && git clean -fdq && git apply --exclude='vmm/*' "$here"/uvm-patches/*.patch
for p in "$here"/uvm-vmm-patches/*.patch; do git apply "$p"; done
