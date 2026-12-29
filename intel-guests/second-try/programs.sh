#!/bin/bash
# programs.sh OUT: on Linux, the programs of the second try besides the VMM, for the Mac and for the guest. ZIG: how to call zig's C compiler (default
# python3's ziglang package); LD64: Apple's linker as conda-forge builds it (cctools' ld), for our first program, which has no libraries.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) top=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$1/guest"; out=$(cd "$1" && pwd)
zig=${ZIG:-python3 -m ziglang cc} ld=${LD64:?}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

library() { # NAME SYMBOL...: enough of a library of macOS to link with it
  local name=$1; shift
  printf -- '--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-macos ]\ninstall-name: /usr/lib/%s.dylib\nexports:\n  - targets: [ arm64-macos ]\n    symbols: [ %s ]\n...\n' "$name" "$(IFS=,; echo "$*")" > "$work/${name%.1}.tbd"
}
library libcompression _compression_decode_buffer
library libz.1 _uncompress _inflateInit_ _inflate _inflateEnd _adler32
library libbz2.1.0 _BZ2_bzBuffToBuffDecompress
mv "$work/libbz2.1.0.tbd" "$work/libbz2.tbd"
mkdir "$work/include"; cp "${HEADERS:-/usr/include}"/{zlib,zconf,bzlib}.h "$work/include"
echo 'enum { COMPRESSION_LZFSE = 0x801 }; size_t compression_decode_buffer(unsigned char *, size_t, const unsigned char *, size_t, void *, int);' > "$work/include/compression.h"

mac() { $zig -target aarch64-macos.15.0 -O2 -Wall -Wextra "$@"; }
mac -o "$out/agent" "$here/agent.c"
mac -I "$work/include" -L "$work" -lz -lcompression -o "$out/payload" "$top/intel-guests/tools/payload.c"

mac -I "$work/include" -L "$work" -lz -lbz2 -lcompression -o "$out/recovery" "$top/intel-guests/recovery/recovery.c"
"$top/packaging/linux/bin/codesign" -s - --force --identifier recovery "$out/recovery"

mac -o "$out/starts.arm64" "$top/intel-guests/speed/speed.c"
$zig -target x86_64-macos.10.13 -O2 -Wall -Wextra -o "$out/starts.x86_64" "$top/intel-guests/speed/speed.c"

make -s -C "$top/vmm/guest" CROSS=1 build/old/{uvm-init,lookup,uvm-pid1.o}
cp "$top"/vmm/guest/build/old/{uvm-init,lookup} "$out/guest/"
"$ld" -arch x86_64 -static -platform_version macos 10.9 10.9 -adhoc_codesign -e _begin -o "$out/guest/uvm-pid1" "$top/vmm/guest/build/old/uvm-pid1.o" 2>&1 | grep -v "option '-F" || true

mkdir "$work/intel"
intel() { # LIBRARY PATH SYMBOL...
  local name=$1 path=$2; shift 2
  printf -- '--- !tapi-tbd\ntbd-version: 4\ntargets: [ x86_64-macos ]\ninstall-name: %s\nexports:\n  - targets: [ x86_64-macos ]\n    symbols: [ %s ]\n...\n' "$path" "$(IFS=,; echo "$*")" > "$work/intel/lib$name.tbd"
}
$zig -target x86_64-macos.10.13 -O2 -Wall -Wextra -fno-stack-protector -c -o "$work/intel/hand.o" "$top/intel-guests/hand/hand.c"
undefined=$("${NM:-llvm-nm}" -u "$work/intel/hand.o" | awk '{print $NF}')
frameworks=/System/Library/Frameworks
intel CoreFoundation $frameworks/CoreFoundation.framework/Versions/A/CoreFoundation $(grep '^_CF' <<< "$undefined")
intel CoreGraphics $frameworks/CoreGraphics.framework/Versions/A/CoreGraphics $(grep '^_CG' <<< "$undefined")
intel IOKit $frameworks/IOKit.framework/Versions/A/IOKit $(grep '^_OSKext' <<< "$undefined")
intel System /usr/lib/libSystem.B.dylib dyld_stub_binder $(grep -v '^_C[FG]\|^_OSKext' <<< "$undefined")
# Apple's linker leaves room for a signature in a program for Intel, zig's doesn't.
"$ld" -arch x86_64 -platform_version macos 10.13 10.13 -adhoc_codesign -L"$work/intel" -lSystem -lCoreFoundation -lCoreGraphics -lIOKit -o "$out/guest/uvm-hand" "$work/intel/hand.o" 2>&1 | grep -v "option '-F" || true
"$top/packaging/linux/bin/codesign" -s - --force --identifier uvm-hand --entitlements "$top/arm64-boot-test/guest/window-entitlements.plist" "$out/guest/uvm-hand"

mkdir "$work/stubs"; ZIG=$zig LD64=$ld "$top/intel-guests/stubs/build.sh" "$out/guest/uvm-stubs" "$work/stubs"
# 10.7's loader knows only the older way to say where a program begins, which zig can't write.
printf '.globl start\nstart: pushq $0\nmovq 8(%%rsp), %%rdi\nleaq 16(%%rsp), %%rsi\nandq $-16, %%rsp\ncall _main\nmovl %%eax, %%edi\ncall _exit\n' > "$work/start.s"
$zig -target x86_64-macos.10.13 -c -o "$work/start.o" "$work/start.s"
for name in stacks no-sound show; do
  $zig -target x86_64-macos.10.13 -O2 -Wall -Wextra -fno-stack-protector -c -o "$work/$name.o" "$top/intel-guests/tools/$name.c"
  intel System /usr/lib/libSystem.B.dylib dyld_stub_binder _exit $("${NM:-llvm-nm}" -u "$work/$name.o" | awk '{print $NF}')
  "$ld" -arch x86_64 -platform_version macos 10.7 10.7 -no_new_main -e start -L"$work/intel" -lSystem -o "$out/guest/uvm-$name" "$work/start.o" "$work/$name.o" 2>&1 | grep -v "option '-F" || true
done
# The tests' eye: without a signature for the versions that know only the older kind of sum, with one and its rights from 10.13 on.
$zig -target x86_64-macos.10.13 -O2 -Wall -Wextra -fno-stack-protector -c -o "$work/apps.o" "$top/intel-guests/tests/apps.c"
undefined=$("${NM:-llvm-nm}" -u "$work/apps.o" | awk '{print $NF}')
intel CoreFoundation $frameworks/CoreFoundation.framework/Versions/A/CoreFoundation $(grep '^_CF' <<< "$undefined")
intel ApplicationServices $frameworks/ApplicationServices.framework/Versions/A/ApplicationServices $(grep '^_CG' <<< "$undefined")
intel System /usr/lib/libSystem.B.dylib dyld_stub_binder _exit $(grep -v '^_C[FG]' <<< "$undefined")
"$ld" -arch x86_64 -platform_version macos 10.7 10.7 -no_new_main -e start -L"$work/intel" -lSystem -lCoreFoundation -lApplicationServices -o "$out/guest/uvm-apps-old" "$work/start.o" "$work/apps.o" 2>&1 | grep -v "option '-F" || true
"$ld" -arch x86_64 -platform_version macos 10.13 10.13 -no_new_main -e start -adhoc_codesign -L"$work/intel" -lSystem -lCoreFoundation -lApplicationServices -o "$out/guest/uvm-apps" "$work/start.o" "$work/apps.o" 2>&1 | grep -v "option '-F" || true
"$top/packaging/linux/bin/codesign" -s - --force --identifier uvm-apps --entitlements "$top/arm64-boot-test/guest/window-entitlements.plist" "$out/guest/uvm-apps"

GOOS=darwin GOARCH=arm64 "$top/vmm/net/gvproxy/build.sh" "$out/gvproxy" "$out/LICENSES.gvproxy"
cp "$here"/guest/{install.sh,install-window.sh,install-full.sh,full-first,full,old-terminal.sh,install-old.sh,desktop.sh,steps,window,alone,quick,small,changes-window,changes-alone,changes-quick,changes-small,changes-cache,var-in-memory,linked-first,tools,build,net.yaml} "$out/guest/"
mkdir -p "$out/guest/uvm-src"
cp "$here"/guest/src/* "$top/intel-guests/speed/speed.c" "$top/vmm/guest/"{lookup.c,json.h,dns_msg.h,net_dhcp.h,net_iokit.h,agent_int.h,uvm.h} "$out/guest/uvm-src/"
for f in $(sed -n 's/^AGENT := //p' "$here/guest/src/Makefile"); do cp "$top/vmm/guest/$f.c" "$out/guest/uvm-src/"; done
