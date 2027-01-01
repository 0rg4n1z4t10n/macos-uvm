#!/bin/bash
# build-linux.sh OUT: the engine for arm64 Linux, to test it without a Mac: linux/hvf.c gives it Apple's calls on KVM.
#
# Runs on x86_64 Linux. SWIFT is a folder with the root file systems of swift:6.2-noble for both processors, amd64/ and
# arm64/ (swift.sh makes it), LD64 the arm64-apple-darwin linker of conda-forge's ld64_osx-arm64.
# OUT gets include/, engine.a and, for what is built with it, cc and link; OUT/engine-run is the engine's own test program.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/source.sh"
mkdir -p "$1" && out=$(cd "$1" && pwd) work=$out/work
: "${SWIFT:?}" "${LD64:?}"
mkdir -p "$work/o" "$work/run" "$work/mod/CEngine"
hh=$(engine_source "$work/source")
patch -s -d "$hh" -p1 < "$here/patches/linux.patch"
perl -i -0pe 's/^(\@_cdecl[^\n]*\n)public func/$1func/mg' "$hh/Sources/Engine/EngineAPI.swift"
rm -rf "$out/include" && cp -r "$hh/Sources/CEngine/include" "$out/include"
cp "$work/source/LICENSE" "$out/LICENSE.engine"

target=aarch64-unknown-linux-gnu host=$SWIFT/amd64/usr/bin root=$SWIFT/arm64
cat > "$out/cc" <<-END
	#!/bin/sh
	exec "$host/clang" -target $target --sysroot="$root" -march=armv8.5-a+crc -Xclang -target-feature -Xclang -rcpc-immo -isystem "$root/usr/lib/swift/Block" "\$@"
END
cat > "$out/link" <<-END
	#!/bin/bash
	exec "$host/swiftc" -target $target -sdk "$root" -resource-dir "$root/usr/lib/swift_static" -static-executable -Xlinker --wrap=hv_vcpu_run \\
		-use-ld=lld -tools-directory "$host" "\$@" "$out/engine.a" -lm
END
chmod +x "$out/cc" "$out/link"

# QEMU 8.2 writes elsewhere with stlur, so no build that runs in it may hold one
mon=(-target arm64-apple-macos11 -march=armv8.5-a+crc -Xclang -target-feature -Xclang -rcpc-immo)
"$host/clang" "${mon[@]}" -O2 -ffreestanding -fno-builtin -fno-stack-protector -mgeneral-regs-only -fno-unwind-tables \
	-fno-asynchronous-unwind-tables -ffixed-x18 -I"$out/include" -c "$hh/Monitor/monitor.c" -o "$work/monitor.o"
"$host/clang" "${mon[@]}" -c "$hh/Monitor/vectors.s" -o "$work/vectors.o"
"$LD64" -arch arm64 -preload -e _mon_init -no_uuid -pagezero_size 0 -segaddr __TEXT 0xF00000000000 \
	-segaddr __DATA 0xF00000200000 -segaddr __EL0 0xF00000400000 -o "$work/monitor.macho" "$work/vectors.o" "$work/monitor.o"
{
	echo '#include "monitor_blob.h"'
	echo 'static const unsigned char blob[] = {'
	od -An -v -tx1 "$work/monitor.macho" | sed 's/ \(..\)/0x\1,/g'
	echo '};'
	echo 'const unsigned char *engine_monitor_macho_ptr(void) { return blob; }'
	echo 'long engine_monitor_macho_size(void) { return sizeof blob; }'
	for s in mon_init mon_vectors mon_enter_guest; do
		echo "const unsigned long long engine_sym_$s = 0x$("$host/llvm-objdump" --syms "$work/monitor.macho" | awk -v s=_$s '$NF == s { print $1 }');"
	done
} > "$work/monitor_blob.c"

c=(-O2 -g -std=gnu11 -D_GNU_SOURCE -w -I"$here/linux/include" -I"$out/include")
for f in "$hh"/Sources/CEngine/{api_atomics,emit_int,emit_sse,emit_x87,latency,recip_tables,translate,x86_decode}.c \
	"$work/monitor_blob.c" "$here"/linux/{hvf,halt}.c; do
	"$out/cc" "${c[@]}" -c "$f" -o "$work/o/$(basename "$f" .c).o" &
done
wait
echo "module CEngine { umbrella \"$out/include\" export * }" > "$work/mod/CEngine/module.modulemap"
swift=("$host/swiftc" -target $target -sdk "$root" -resource-dir "$root/usr/lib/swift_static" -static-executable
	-swift-version 5 -O -wmo -suppress-warnings -I "$work/mod/CEngine" -I "$here/linux/include" -Xcc -I"$out/include"
	-Xcc -I"$here/linux/include" -import-objc-header "$here/linux/include/apple.h" -tools-directory "$host")
"${swift[@]}" -disable-cmo -parse-as-library -module-name Engine -c "$hh"/Sources/Engine/*.swift -o "$work/o/Engine.o"
rm -f "$out/engine.a" && "$host/llvm-ar" rcs "$out/engine.a" "$work"/o/*.o
if [ -z "${LIBRARY_ONLY:-}" ]; then
	"${swift[@]}" -parse-as-library -module-name Engine -emit-module -emit-module-path "$work/run/Engine.swiftmodule" -c "$hh"/Sources/Engine/*.swift -o "$work/run/Engine.o"
	"${swift[@]}" -module-name engine_run -I "$work/run" -c "$hh"/Sources/engine-run/*.swift -o "$work/run/engine-run.o"
	"${swift[@]}" -use-ld=lld -Xlinker --wrap=hv_vcpu_run -o "$out/engine-run" "$work"/run/*.o $(ls "$work"/o/*.o | grep -v /Engine.o) -lm
fi
ls -l "$out"
