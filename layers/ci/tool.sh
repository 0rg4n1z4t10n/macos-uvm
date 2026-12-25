#!/bin/bash
# tool.sh TOOL OUT: on Linux, download TOOL's macOS files for both kinds of Mac, check them, run the recipe's install
# script on them as the VM would, and compare the result with the recovery base. Then run the tool's test with the
# Linux build of the same tool, where this runner has one, to test the test.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tool=$1; mkdir -p "$2"; out=$(cd "$2" && pwd)
export UVM_LAYERS_CACHE=${RUNNER_TEMP:-/tmp}/layers
for arch in x86_64 arm64; do
  grep -qE "^($arch|universal) " "$here/$tool/sources.txt" || { echo "== $tool $arch: the maker has no build"; continue; }
  "$here/tools/fetch.sh" "$tool" "$arch" || continue
  layer=${RUNNER_TEMP:-/tmp}/layer/$tool-$arch
  rm -rf "$layer"; mkdir -p "$layer"
  mv "$here/$tool/files" "$layer/files"
  if [ -f "$here/$tool/install.sh" ]; then
    (cd "$layer" && UVM_DATA=$layer bash "$here/$tool/install.sh") || echo "INSTALL FAILED: $tool $arch"
  fi
  python3 -I "$here/tools/analyze.py" --json "$out/$tool-$arch.json" "$here/base/24H241" "$layer" "$tool $arch"
  (cd "$layer" && find . -maxdepth 2 | sort | head -60) > "$out/$tool-$arch.files"
done
if [ -f "$here/$tool/test.sh" ]; then
  echo "== $tool: test script with this runner's own programs"
  LIMIT=300 timeout 900 bash "$here/$tool/test.sh"
fi
exit 0
