#!/bin/bash
# Homebrew's packages for Intel Macs are made for /usr/local and work nowhere else, and that folder is on the base's disk, which is read-only and
# has no space left. So a small file system in memory goes over it, with what was there and links to a folder on the work disk.
set -euo pipefail
prefix=${1:-/usr/local} state=${UVM_STATE:-/Volumes/uvmwork}/homebrew
[ "$(uname -m)" = arm64 ] && prefix=${1:-/opt/homebrew}
mkdir -p "$state"/{cache,logs,tmp}
if [ "$prefix" = /usr/local ] && ! mount | grep -q ' on /usr/local '; then
  mkdir -p "$state/before" && cp -R /usr/local/. "$state/before/"
  mount_tmpfs -s 33554432 /usr/local
  cp -R "$state/before/." /usr/local/
fi
mkdir -p "$prefix"
for d in bin etc include lib opt sbin share var Cellar Caskroom Frameworks; do
  mkdir -p "$state/$d"
  [ -e "$prefix/$d" ] || ln -s "$state/$d" "$prefix/$d"
done
ln -sfn /Volumes/homebrew/Homebrew/bin/brew "$state/bin/brew"
# Homebrew runs as root only inside containers, which it knows by this file.
[ -e /.dockerenv ] || : > /.dockerenv
# On Intel it installs nothing without this file. It needs the tools for codesign, which the base has, and for packages that it has to compile.
dev=/Library/Developer/CommandLineTools
if [ ! -e "$dev/usr/bin/clang" ]; then
  if [ -d /Volumes/clt ]; then mkdir -p "${dev%/*}"; ln -sfn /Volumes/clt/CommandLineTools "$dev"
  elif [ -d /Volumes/cc ]; then mkdir -p "$dev/usr/bin"; ln -sf /Volumes/cc/bin/* "$dev/usr/bin/"; fi
fi
echo "Homebrew is in $prefix"
