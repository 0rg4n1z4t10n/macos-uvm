#!/bin/bash
# Compile and link the C that Macs build, on Linux: build.sh TREE ZIG FILE...
# FILE... are the files to take from TREE. Prints one line per problem.
# KEEP=DIR keeps the uvm-vmm-core, uvm-keeper and uvm-vmm-guest.so it links there.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tree=$1 zig=$2; shift 2
check=$here/../../hv/linux-check
work=$(mktemp -d); trap 'rm -r "$work"' EXIT
mkdir "$work/bin" "$work/tree"
ln -s "$check/bin/dtrace" "$check/bin/lipo" "$work/bin/"
for t in clang cc; do ln -s "$check/bin/clang" "$work/bin/$t"; done
for t in codesign strip ld; do ln -s "$(type -P true)" "$work/bin/$t"; done
printf '%s\n' "$@" | grep -E '^(VERSION$|vmm/(hv|guest|tools|launcher|toggles)/)' | tar -C "$tree" -cf - -T - | tar -xf - -C "$work/tree" || exit 1
export PATH=$work/bin:$PATH ZIG=$zig ZIG_GLOBAL_CACHE_DIR=${ZIG_GLOBAL_CACHE_DIR:-$(dirname "$zig")/../zig-cache}
cd "$work/tree/vmm" || exit 1

problems() { # DIR LOG RC
  [ "$3" = 0 ] && return
  grep -E '^[^ :]+:[0-9]+:[0-9]+: (fatal )?error:' "$2" | sort -u | sed "s|^|vmm/$1/|" | head -15 | grep . && return
  echo "vmm/$1: build failed:"
  grep -E 'error:|No rule' "$2" | sort -u | grep . | head -10 || tail -5 "$2"
}
targets() { [ "$1" = hv ] && echo core || echo all; }

pids=()
: > "$work/none.out"
for d in hv guest; do
  [ -f "$d/Makefile" ] || continue
  ( make -C "$d" -k -j"$(nproc)" "$(targets $d)" > "$work/$d.log" 2>&1; problems $d "$work/$d.log" $? ) > "$work/$d.out" &
  pids+=($!)
done
if ls tools/*.c > /dev/null 2>&1; then
  ( cd tools; for f in *.c; do clang -O2 -Wall -c -o /dev/null "$f" || bad=1; done > "$work/tools.log" 2>&1
    problems tools "$work/tools.log" "${bad:-0}" ) > "$work/tools.out" &
  pids+=($!)
fi
wait ${pids[@]+"${pids[@]}"}
[ -n "${KEEP:-}" ] && [ -f hv/build/uvm-vmm-core ] && mkdir -p "$KEEP" && cp hv/build/uvm-{vmm-core,keeper,vmm-guest.so} "$KEEP/"
cat "$work"/*.out | tee "$work/all"
[ ! -s "$work/all" ]
