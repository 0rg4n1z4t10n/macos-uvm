#!/bin/bash
# stubs.sh ZIG --missing LIST | --have LIST: after fetch.sh, on a Mac or Linux with python3: stand-ins for the frameworks that the browsers
# link and the base lacks (tools/stubs.py), one set per browser, into files/stubs.tar.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
zig=$1 how=$2 list=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir "$work/stubs"
for z in "$here"/files/*.zip; do
  n=$(basename "$z" .zip); mkdir "$work/$n"; unzip -q "$z" -d "$work/$n"
  echo "-- $n"
  python3 -I "$here/../tools/stubs.py" "$how" "$list" --arch "${ARCH:-x86_64}" --zig "$zig" "$work/stubs/$n" "$work/$n"
  rm -rf "${work:?}/$n"
done
tar -C "$work" -cf "$here/files/stubs.tar" stubs
