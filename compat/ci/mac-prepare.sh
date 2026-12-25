#!/bin/bash
# The VMM that compat/vmm-ref names, with our patches, built in ./vmm-src.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
git init -q vmm-src && cd vmm-src
git fetch -q --depth 1 https://github.com/0rg4n1z4t10n/macos-uvm.git "$(cat "$here/../vmm-ref")" && git checkout -q FETCH_HEAD
git apply "$here"/../vmm-patches/{0001,000[3-9],00[1-9][0-9]}-*.patch
make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 || { grep -A3 error make.log | head -60; exit 1; }
ls -la vmm/hv/build/uvm-vmm-core
sw_vers; sysctl -n machdep.cpu.brand_string; df -h /
