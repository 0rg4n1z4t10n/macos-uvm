#!/bin/bash
# layer-stubs.sh TOOL ZIG --missing LIST | --have LIST: after fetch.sh, on a Mac or Linux with python3: files/stubs.tar with stand-ins (stubs.py) for
# the frameworks that the programs for ARCH (x86_64, aarch64) in TOOL's downloads link and the base lacks.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tool=$1 zig=$2 how=$3 list=$4
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
for f in "$here/$tool"/files/*.tar.gz; do mkdir -p "$work/in"; tar -C "$work/in" -xf "$f"; done
python3 -I "$here/tools/stubs.py" "$how" "$list" --arch "${ARCH:-x86_64}" --zig "$zig" "$work/stubs" "$work"/in/*
tar -C "$work" -cf "$here/$tool/files/stubs.tar" stubs
