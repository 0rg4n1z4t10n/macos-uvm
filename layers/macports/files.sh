#!/bin/bash
# On the host, a Mac or Linux: MacPorts' /opt/local out of its installer package into files/local.tar.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
pkg=$(ls "$here"/files/*.pkg)
if [ "$(uname)" = Darwin ]; then pkgutil --expand-full "$pkg" "$work/p"; else "$here/../tools/unpack.sh" "$pkg" "$work/p"; fi
local=$(find "$work/p" -type d -path '*/opt/local' | head -1)
[ -n "$local" ] || { echo "no /opt/local in the package" >&2; exit 1; }
tar -C "$local" -cf "$here/files/local.tar" .
rm "$pkg"
