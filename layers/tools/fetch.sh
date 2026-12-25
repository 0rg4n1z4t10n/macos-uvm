#!/bin/bash
# fetch.sh TOOL [x86_64|arm64]: download what TOOL's sources.txt names into TOOL/files and check it.
# Runs on the host, a Mac or Linux, before `uvm build layers/TOOL`; the VM needs no network and no shasum then.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tool=$1 arch=${2:-$(uname -m)}
cache=${UVM_LAYERS_CACHE:-$HOME/Library/Caches/macos-uvm/layers}
sha256() { if command -v shasum > /dev/null; then shasum -a 256 "$1"; else sha256sum "$1"; fi | cut -d' ' -f1; }
cd "$here/$tool"
rm -rf files; mkdir -p files "$cache"
while read -r a file sum url _; do
  case $a in "$arch"|universal) ;; *) continue ;; esac
  kept=$cache/$sum
  if [ ! -f "$kept" ]; then
    auth=()
    case $url in https://ghcr.io/*) auth=(-H 'Authorization: Bearer QQ==') ;; esac
    curl -fsSL --retry 4 ${auth[@]+"${auth[@]}"} -o "$kept.part" "$url"
    got=$(sha256 "$kept.part")
    [ "$got" = "$sum" ] || { echo "$tool: $file has checksum $got, expected $sum" >&2; exit 1; }
    mv "$kept.part" "$kept"
  fi
  cp "$kept" "files/$file"
  echo "$tool: $file checked"
done < sources.txt
[ -n "$(ls files)" ] || { echo "$tool: nothing for $arch in sources.txt" >&2; exit 1; }
