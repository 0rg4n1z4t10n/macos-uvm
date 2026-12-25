#!/bin/bash
# A microVM from this Mac's own system: nothing is downloaded, and nothing on the Mac is changed.
#   hostbase.sh live VMDIR           start a VM that uses the host's kernel and reads the host's files as it runs
#   hostbase.sh map [full|small]     only the base of live, which is kept: prints its folder
#   hostbase.sh recipe [full|small]  what another Mac needs to make the same base from its own files, without any of Apple's: JSON, for an image's manifest
#   hostbase.sh from RECIPE          makes that base and prints its folder; exit 3 if this Mac's macOS is another one
#   hostbase.sh image DIR [small|full]   make an image that holds its own kernel and files, for any Intel Mac
#   hostbase.sh boot DIR VMDIR       start a VM from such an image
#   hostbase.sh stop VMDIR
# DIR/image.json says which macOS it was made from and how its library cache is signed (cache_hashes: uvm-start turns the
# cache check off for "later"); DIR/sources.sha256 has the hash of every file of macOS's taken.
# Env: BUILD (refuse a Mac with another build of macOS, such as 24H241), those of ci/direct-boot.sh (CPUS, MEM, NET, NETKEY, BOOT_ARGS ...), CACHE (where maps are kept, one for each
# version of macOS), KERNEL (a kernel collection to use in place of the host's, or the packed kernel of macOS up to 10.15), CACHE_HASHES (later: the library cache's signature in two parts,
# for a VMM that starts the kernel itself, which image.json records for direct-boot.sh and uvm-start; code: in one; hostfs.c has more; later by default,
# docs/boot-decisions.md §47), FILES (live: full, the default, or small), WARM, KEEP and JOB (base-spec.sh).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
hostfs=${HOSTFS:-$here/build/hostfs}
kernel=${KERNEL:-/System/Library/KernelCollections/BootKernelExtensions.kc}
CACHE=${CACHE:-$HOME/Library/Caches/macos-uvm/host}
[ -x "$hostfs" ] || make -s -C "$here"
if [ -n "${BUILD:-}" ] && [ "$(sw_vers -buildVersion)" != "$BUILD" ]; then
  echo "this Mac has build $(sw_vers -buildVersion) of macOS, not $BUILD" >&2; exit 3
fi
version() { plutil -extract "$1" raw "${ROOT:-}/System/Library/CoreServices/SystemVersion.plist"; }
# Two parts need the VMM's change to the kernel's shared region, which isn't found in macOS 26's yet: there commands would wait for the whole
# signature, slower than one part (131 on 26.7.3).
[ -n "${CACHE_HASHES:-}" ] || { major=$(version ProductVersion 2> /dev/null || echo 0); [ "${major%%.*}" -ge 26 ] 2> /dev/null && CACHE_HASHES=code || CACHE_HASHES=later; }
export CACHE_HASHES
field() { sed -n "s/.*\"$1\" *: *\"\{0,1\}\([^\",}]*\).*/\1/p" "$2" | head -1; }

# A folder with image.json and disk.map, or disk.img and boot.kc.
make_base() { # KIND WHAT DIR
  local new=$3.new t0=$SECONDS
  rm -rf "$new"; mkdir -p "$new"
  WORK=$new/work "$here/base-spec.sh" "$2" > "$new/spec"
  "$hostfs" map "$new/spec" "$new/disk.map" > "$new/disk.json"
  rm -rf "$new/work"
  if [ "$1" = image ]; then
    "$hostfs" copy "$new/disk.map" "$new/disk.img" "$new/sources.sha256"
    shasum -a 256 "$kernel" >> "$new/sources.sha256"
    rm "$new/disk.map"
  fi
  case $(head -c 4 "$kernel" | od -An -tx1 | tr -d ' ') in
    636f6d70|cafebabe) python3 "$here/../tools/unpack-kernel.py" "$kernel" "$new/boot.kc" ;;
    *) cp "$kernel" "$new/boot.kc" ;;
  esac
  chmod u+w "$new/boot.kc"
  echo "media=$(field volume "$new/disk.json")" > "$new/boot-uuid"
  { printf '{"format": 1, "macOS": "%s", "build": "%s", "arch": "%s", "files": "%s", "volume": "%s", "cache_hashes": "%s",\n' \
      "$(version ProductVersion)" "$(version ProductBuildVersion)" "$(uname -m)" "$2" "$(field volume "$new/disk.json")" "$CACHE_HASHES"
    printf ' "kernel": {"path": "%s", "sha256": "%s"},\n' "$kernel" "$(shasum -a 256 "$kernel" | cut -c1-64)"
    [ "$1" = map ] || printf ' "sources": "%s",\n' "$(shasum -a 256 "$new/sources.sha256" | cut -c1-64)"
    printf ' "disk": %s}\n' "$(cat "$new/disk.json")"; } > "$new/image.json"
  rm "$new/disk.json"
  rm -rf "$3"; mv "$new" "$3"
  echo "$3 made in $((SECONDS - t0)) s: $(tail -1 "$3/image.json")"
}

# All that decides what a map holds, but for the host's own files, which hostfs and the VMM check.
inputs() {
  local guest=${GUEST:-$here/../guest/build}
  echo "$1 $CACHE_HASHES $kernel ${ROOT:-} ${LIBNETWORK:-} ${KEEP:-} ${JOB:-}"
  cat "$here/base-spec.sh" "$here"/../recovery/{com.github.uvm.*.plist,datavolume.sh,rc.cdrom.sh} "$here"/../guest/warm/*.txt \
    "$hostfs" "$guest"/{uvm-*,lookup} ${WARM:+"$WARM"} ${EXTRA:+"$EXTRA"} 2> /dev/null || true
  [ -z "${EXTRA:-}" ] || awk -F '\t' '$1 == "file" {print $2}' "$EXTRA" | tr '\n' '\0' | xargs -0 cat 2> /dev/null || true
}

# The kept map for this macOS and these guest programs, made if it isn't there: sets base.
mapped() {
  local what=${1:-${FILES:-full}}
  base=$CACHE/$(sw_vers -buildVersion)-$(inputs "$what" | shasum | cut -c1-12)
  mkdir -p "$CACHE"
  [ -f "$base/image.json" ] || make_base map "$what" "$base" >&2
}
start() { "$here/../ci/direct-boot.sh" "$(ls "$1"/disk.*)" "$2"; }

case ${1:-} in
  live) mapped; start "$base" "$2" ;;
  map) mapped "${2:-}"; echo "$base" ;;
  recipe)
    mapped "${2:-}"; f=$base/image.json
    printf '{"kind": "host-recipe", "macOS": "%s", "build": "%s", "arch": "%s", "files": "%s", "system": "%s", "kernel": "%s"}\n' \
      "$(field macOS "$f")" "$(field build "$f")" "$(field arch "$f")" "$(field files "$f")" "$(field system "$f")" "$(sed -n 's/.*"sha256": "\([0-9a-f]*\)".*/\1/p' "$f" | head -1)" ;;
  from)
    build=$(field build "$2") here_build=$(sw_vers -buildVersion)
    [ "$build" = "$here_build" ] || { echo "made on build $build of macOS, this Mac has $here_build" >&2; exit 3; }
    mapped "$(field files "$2")"
    mine=$(field system "$base/image.json") sum=$(sed -n 's/.*"sha256": "\([0-9a-f]*\)".*/\1/p' "$base/image.json" | head -1)
    [ "$(field system "$2")" = "$mine" ] || { echo "this Mac's system files differ from the recipe's ($mine)" >&2; exit 3; }
    [ "$(field kernel "$2")" = "$sum" ] || { echo "this Mac's kernel differs from the recipe's ($sum)" >&2; exit 3; }
    echo "$base" ;;
  image) mkdir -p "$(dirname "$2")"; make_base image "${3:-small}" "$(cd "$(dirname "$2")" && pwd)/$(basename "$2")" ;;
  boot) start "$(cd "$2" && pwd)" "$3" ;;
  stop) "$here/../ci/direct-boot.sh" --stop "$2" ;;
  *) sed -n '2,/^set /s/^# \{0,1\}//p' "$0" | grep -v '^set '; exit 64 ;;
esac
