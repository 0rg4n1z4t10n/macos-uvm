#!/bin/bash
# prepare.sh TOOL [x86_64|arm64]: everything that `uvm build layers/TOOL` needs beforehand, on a Mac or Linux with python3: the checked downloads, and for
# apps their stand-ins for libraries that recovery lacks. Those are compiled with zig: ZIG, one on the PATH, or on a Mac the one of the cc layer.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tool=$1 arch=${2:-$(uname -m)} have=$here/base/24H241-libraries.txt
export ARCH=${arch/arm64/aarch64}
[ -f "$here/$tool/uvm.yaml" ] || { echo "no recipe $tool; there are $(cd "$here" && ls -d */uvm.yaml | cut -d/ -f1 | tr '\n' ' ')" >&2; exit 2; }
zig() {
  local host at
  zig=${ZIG:-$(command -v zig || true)}
  [ -z "$zig" ] || return 0
  [ "$(uname)" = Darwin ] || { echo "$tool needs zig 0.17: set ZIG" >&2; exit 1; }
  host=$(uname -m); at=${UVM_LAYERS_CACHE:-$HOME/Library/Caches/macos-uvm/layers}/zig-$host
  if [ ! -x "$at/ziglang/zig" ]; then
    "$here/tools/fetch.sh" cc "$host"
    mkdir -p "$at" && unzip -qo "$here"/cc/files/ziglang-*.whl -d "$at" && chmod 755 "$at/ziglang/zig"
  fi
  zig=$at/ziglang/zig
}
case $tool in
  clt) exec "$here/clt/copy.sh" ;;
  basics) echo "basics is compiled on Linux: ZIG=zig layers/basics/build.sh layers/basics/files" >&2; exit 1 ;;
  java|playwright|firefox|chrome|vscode|zed) zig ;;
  cocoapods|fastlane) [ -d "$here/basics/files/x86_64/bin" ] || { echo "$tool needs layers/basics/files, see layers/basics/uvm.yaml" >&2; exit 1; } ;;
esac
"$here/tools/fetch.sh" "$tool" "$arch"
case $tool in
  macports) "$here/macports/files.sh" ;;
  java) "$here/tools/layer-stubs.sh" java "$zig" --have "$have" ;;
  playwright) "$here/playwright/stubs.sh" "$zig" --have "$have" ;;
  firefox|chrome|vscode|zed) "$here/tools/app-files.sh" "$tool" "$zig" --have "$have" ;;
esac
