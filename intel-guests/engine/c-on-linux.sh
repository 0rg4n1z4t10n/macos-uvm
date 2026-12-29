#!/bin/bash
# c-on-linux.sh OUT: after on-linux.sh, our C parts and the monitor of the engine as they are in this tree, in place of those that the Mac built, in OUT/engine.a. Swift's part stays the Mac's, and halt.c, which
# needs a header of Apple's.
# CLANG: the compiler for the monitor (default: the one in Swift's own image, by docker); LD64: Apple's linker for arm64, as conda-forge builds it; ZIG and TREE as for on-linux.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd)
. "$here/source.sh"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
rm -rf "$out/include"; hh=$(engine_source "$out/source"); cp -R "$hh/Sources/CEngine/include" "$out/include"
cd "$hh"; mkdir "$work/c"
clang() { if [ -n "${CLANG:-}" ]; then "$CLANG" "$@"; else docker run --rm -u "$(id -u)" -v "$hh:$hh" -v "$work:$work" -w "$hh" docker.io/library/swift:6.2.4-noble clang "$@"; fi; }
clang -target arm64-apple-macos11 -march=armv8.5-a+crc -O2 -ffreestanding -fno-builtin -fno-stack-protector -mgeneral-regs-only -fno-unwind-tables -fno-asynchronous-unwind-tables -ffixed-x18 \
	-ISources/CEngine/include -c Monitor/monitor.c -o "$work/monitor.o"
clang -target arm64-apple-macos11 -march=armv8.5-a+crc -c Monitor/vectors.s -o "$work/vectors.o"
"${LD64:?}" -arch arm64 -preload -e _mon_init -no_uuid -pagezero_size 0 -segaddr __TEXT 0xF00000000000 -segaddr __DATA 0xF00000200000 -segaddr __EL0 0xF00000400000 -o "$work/monitor.macho" "$work/vectors.o" "$work/monitor.o"
{
	echo '#include "monitor_blob.h"'; echo 'static const unsigned char blob[] = {'; od -An -v -tx1 "$work/monitor.macho" | sed 's/ \(..\)/0x\1,/g'; echo '};'
	echo 'const unsigned char *engine_monitor_macho_ptr(void) { return blob; }'; echo 'long engine_monitor_macho_size(void) { return sizeof blob; }'
	for s in mon_init mon_vectors mon_enter_guest; do echo "const unsigned long long engine_sym_$s = 0x$(llvm-objdump --syms "$work/monitor.macho" | awk -v s=_$s '$NF == s { print $1 }');"; done
} > "$work/monitor_blob.c"
for f in $(cd Sources/CEngine && llvm-ar t "$out/engine.a" | sed -n 's/\.c\.o$/.c/p'); do
	case $f in halt.c) continue ;; monitor_blob.c) f=$work/$f ;; *) f=Sources/CEngine/$f; [ -f "$f" ] || continue ;; esac
	"$out/cc" -O2 -std=gnu11 -w -ISources/CEngine/include -c "$f" -o "$work/c/${f##*/}.o"
done
llvm-ar r "$out/engine.a" "$work"/c/*.o 2> /dev/null; llvm-ranlib "$out/engine.a" 2> /dev/null || true
