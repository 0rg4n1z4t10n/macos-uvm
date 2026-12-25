#!/bin/bash
# Homebrew's packages for Intel Macs are made for /usr/local and work nowhere else, and that folder is on the base's read-only
# disk. The VM's copy of that disk is its own, so it is opened for writing for a moment, for links to a folder on the work disk.
set -euo pipefail
prefix=${1:-/usr/local} state=${UVM_STATE:-/Volumes/uvmwork}/homebrew
[ "$(uname -m)" = arm64 ] && prefix=${1:-/opt/homebrew}
[ "$prefix" = /usr/local ] && mount -uw /
mkdir -p "$prefix" "$state"/{cache,logs,tmp}
for d in bin etc include lib opt sbin share var Cellar Caskroom Frameworks; do
  mkdir -p "$state/$d"
  [ -e "$prefix/$d" ] || ln -s "$state/$d" "$prefix/$d"
done
ln -sfn /Volumes/homebrew/Homebrew/bin/brew "$state/bin/brew"
# Homebrew runs as root only inside containers, which it knows by this file.
[ -e /.dockerenv ] || : > /.dockerenv
[ "$prefix" = /usr/local ] && mount -ur / 2> /dev/null || true
# On Intel it installs nothing without this file. It needs the tools for codesign, which the base has, and for packages that it has to compile.
dev=/Library/Developer/CommandLineTools
if [ ! -e "$dev/usr/bin/clang" ]; then
  if [ -d /Volumes/clt ]; then mkdir -p "${dev%/*}"; ln -sfn /Volumes/clt/CommandLineTools "$dev"
  elif [ -d /Volumes/cc ]; then mkdir -p "$dev/usr/bin"; ln -sf /Volumes/cc/bin/* "$dev/usr/bin/"; fi
fi
echo "Homebrew is in $prefix"
