#!/bin/bash
# A microVM from this Mac's own system: nothing is downloaded, and nothing on the Mac is changed.
#   hostbase.sh live VMDIR           start a VM that uses the host's kernel and reads the host's files as it runs
#   hostbase.sh image DIR [small|full]   make an image that holds its own kernel and files, for any Intel Mac
#   hostbase.sh boot DIR VMDIR       start a VM from such an image
#   hostbase.sh stop VMDIR
# DIR/image.json says which macOS it was made from; DIR/sources.sha256 has the hash of every file taken
# (empty with build/no-sums, for the test sessions: the hashes take as long as the rest).
# Env: BUILD (refuse a Mac with another build of macOS, such as 24H241), those of ci/direct-boot.sh (CPUS, MEM, NET, NETKEY, BOOT_ARGS ...), CACHE (where maps are kept, one for each
# version of macOS), KERNEL (a kernel collection to use in place of the host's), CACHE_HASHES (later: the library cache's signature in two parts,
# for a VMM that starts the kernel itself; code: in one; hostfs.c has more).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
hostfs=${HOSTFS:-$here/build/hostfs}
kernel=${KERNEL:-/System/Library/KernelCollections/BootKernelExtensions.kc}
CACHE=${CACHE:-$HOME/Library/Caches/macos-uvm/host}
export CACHE_HASHES=${CACHE_HASHES:-later}
[ -x "$hostfs" ] || make -s -C "$here"
if [ -n "${BUILD:-}" ] && [ "$(sw_vers -buildVersion)" != "$BUILD" ]; then
  echo "this Mac has build $(sw_vers -buildVersion) of macOS, not $BUILD" >&2; exit 3
fi
abs() { mkdir -p "$1"; (cd "$1" && pwd); }
version() { plutil -extract "$1" raw "${ROOT:-}/System/Library/CoreServices/SystemVersion.plist"; }
field() { sed -n "s/.*\"$1\": \"\{0,1\}\([^\",}]*\).*/\1/p" "$2" | head -1; }

# The SHA-256 of each file named on standard input, sorted by name; DIR holds the parts. perl's shasum takes one processor: four at once took 21 and 24 s
# on GitHub's Macs, one 54 and 77.
sums() { # DIR
  mkdir "$1"
  tr '\n' '\0' | xargs -0 -n 200 -P "$(getconf _NPROCESSORS_ONLN)" sh -c 'shasum -a 256 "$@" >> "$0/$$"' "$1"
  LC_ALL=C sort -k2 "$1"/*
  rm -r "$1"
}

# A folder with image.json and disk.map, or disk.img and boot.kc.
make_base() { # KIND WHAT DIR
  local new=$3.new t0=$SECONDS mapped copied=$SECONDS
  rm -rf "$new"; mkdir -p "$new"
  "$here/base-spec.sh" "$2" > "$new/spec"
  "$hostfs" map "$new/spec" "$new/disk.map" > "$new/disk.json"
  mapped=$SECONDS
  if [ "$1" = image ]; then
    [ ! -e "$here/build/no-sums" ] || export HOSTFS_COPIERS=${HOSTFS_COPIERS:-4}
    "$hostfs" copy "$new/disk.map" "$new/disk.img"
    copied=$SECONDS
    if [ -e "$here/build/no-sums" ]; then : > "$new/sources.sha256"
    else { "$hostfs" list "$new/disk.map" | cut -f2-; echo "$kernel"; } | sums "$new/sums" > "$new/sources.sha256"; fi
    rm "$new/disk.map"
  fi
  [ "$1" = map ] || { cp "$kernel" "$new/boot.kc"; chmod u+w "$new/boot.kc"; }
  { printf '{"format": 1, "macOS": "%s", "build": "%s", "arch": "%s", "files": "%s", "volume": "%s",\n' \
      "$(version ProductVersion)" "$(version ProductBuildVersion)" "$(uname -m)" "$2" "$(field volume "$new/disk.json")"
    printf ' "kernel": {"path": "%s", "sha256": "%s"},\n' "$kernel" "$(shasum -a 256 "$kernel" | cut -c1-64)"
    [ "$1" = map ] || printf ' "sources": "%s",\n' "$(shasum -a 256 "$new/sources.sha256" | cut -c1-64)"
    printf ' "disk": %s}\n' "$(cat "$new/disk.json")"; } > "$new/image.json"
  rm "$new/disk.json"
  rm -rf "$3"; mv "$new" "$3"
  [ "$1" = map ] || echo "files listed after $((mapped - t0)) s, copied after $((copied - t0)), hashed after $((SECONDS - t0))"
  echo "$3 made in $((SECONDS - t0)) s: $(tail -1 "$3/image.json")"
}

start() { # BASE VMDIR
  local vm kc=$1/boot.kc; vm=$(abs "$2")
  [ -f "$kc" ] || kc=$kernel
  if [ -n "${NETKEY:-}" ]; then
    if [ ! -f "$1/boot-net.kc" ] || [ "$(cat "$1/netkey")" != "$NETKEY" ]; then
      cp "$kc" "$1/boot-net.kc.new"; chmod u+w "$1/boot-net.kc.new"
      python3 "$here/../guest/netkey.py" "$1/boot-net.kc.new" "$NETKEY" > /dev/null
      echo "$NETKEY" > "$1/netkey"; mv "$1/boot-net.kc.new" "$1/boot-net.kc"
    fi
    kc=$1/boot-net.kc
  fi
  rm -f "$vm/boot.kc"; ln -s "$kc" "$vm/boot.kc"
  echo "media=$(field volume "$1/image.json")" > "$vm/boot-uuid"
  "$here/../ci/direct-boot.sh" "$(ls "$1"/disk.*)" "$vm"
}

case ${1:-} in
  live)
    base=$CACHE/$(sw_vers -buildVersion)-$("$here/base-spec.sh" full | cat - <(echo "$CACHE_HASHES") "$hostfs" "$here"/../guest/build/uvm-* 2> /dev/null | shasum | cut -c1-12)
    mkdir -p "$CACHE"
    [ -f "$base/image.json" ] || make_base map full "$base"
    start "$base" "$2" ;;
  image) mkdir -p "$(dirname "$2")"; make_base image "${3:-small}" "$(cd "$(dirname "$2")" && pwd)/$(basename "$2")" ;;
  boot) start "$(cd "$2" && pwd)" "$3" ;;
  stop) "$here/../ci/direct-boot.sh" --stop "$2" ;;
  *) sed -n '2,/^set /s/^# \{0,1\}//p' "$0" | grep -v '^set '; exit 64 ;;
esac
