#!/bin/bash
# sources.sh OUT.tar: the exact source code of every program in this layer, checked against sources.lock, with the scripts that build it: what the
# GPL asks to be offered beside the layer when it is published.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/basics/src"; cp -R "$here"/{build.sh,sources.lock,uvm.yaml,bin} "$work/basics/"
while read -r name _ url sum; do
  case $name in ''|\#*) continue ;; esac
  f=$work/basics/src/${name}_${url##*/}
  curl -fsSL --connect-timeout 20 --retry 2 -o "$f" "$url" || curl -fsSL --retry 2 -o "$f" "${url/ftp.gnu.org/mirrors.kernel.org}"
  echo "$sum  $f" | sha256sum -c --quiet
done < "$here/sources.lock"
printf 'Build: ZIG=zig SRC=$PWD/src ./build.sh OUT\n' > "$work/basics/README"
tar -C "$work" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf "$1" basics
echo "$1: $(ls "$work/basics/src" | wc -l) sources, $(($(wc -c < "$1") / 1000000)) MB"
