#!/bin/bash
# swift-check.sh VERSION WORK: on Linux, all of a macOS unpacked by whole-macos.py and by uvm itself (WholeMacOS.swift in patch/): both have to give the same.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) v=$1; mkdir -p "$2"; w=$(cd "$2" && pwd)
"$here/../ci/uvm-tree.sh" "$w"
(cd "$w/uvm-src" && git apply "$here"/../toggles/patch/*.patch "$here"/patch/*.patch)
python3 "$here/whole-macos.py" "$v" "$w/one"
(cd "$w/one" && find System/Volumes/Preboot -type f -exec sha256sum {} +) > "$w/cache" 2> /dev/null || true
chmod -R u+w "$w/one"; rm -r "$w/one"
docker run --rm -v "$w:$w" -w "$w/uvm-src" -e UVM_TEST_WHOLE_MACOS="$v=$w/two" swift:6.0-noble bash -c \
  "git config --global --add safe.directory '*'; swift build -c release -Xswiftc -enable-testing --build-tests 2>&1 | tail -3 && swift test -c release -Xswiftc -enable-testing --skip-build --filter testAppleStillServesTheWhole; chown -R $(id -u) $w/two $w/two.facts"
[ ! -s "$w/cache" ] || (cd "$w/two" && sha256sum -c "$w/cache")
python3 "$here/same.py" "$w/one" "$w/two"
