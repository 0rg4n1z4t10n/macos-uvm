#!/bin/bash
# uvm-tree.sh DIR [all]: uvm at compat/uvm-ref with compat/uvm-patches in DIR/uvm-src, with "all" those of toggles and whole too; again from clean files if it is there.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); mkdir -p "$1"; src=$(cd "$1" && pwd)/uvm-src repo=https://github.com/0rg4n1z4t10n/macos-uvm.git
if [ ! -d "$src" ]; then
  git init -q "$src.new" && cd "$src.new" && git fetch -q --depth 1 $repo "$(cat "$here/uvm-ref")" && git checkout -q FETCH_HEAD && cd .. && mv "$src.new" "$src"
fi
cd "$src" && git checkout -q -f . && git clean -fdq && git apply "$here"/uvm-patches/*.patch
[ "${2:-}" != all ] || git apply "$here"/toggles/patch/*.patch "$here"/whole/patch/*.patch
