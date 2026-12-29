#!/bin/bash
# build.sh OUT: on Linux, ask-apple for Intel Macs with 10.7 and later. ZIG: how to call zig's C compiler; LD64: Apple's linker for x86_64, as conda-forge builds it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) zig=${ZIG:-python3 -m ziglang cc} ld=${LD64:?} out=$1
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
library() { # NAME PATH SYMBOL...: enough of a library of macOS to link with it
  local name=$1 path=$2; shift 2
  printf -- '--- !tapi-tbd\ntbd-version: 4\ntargets: [ x86_64-macos ]\ninstall-name: %s\nexports:\n  - targets: [ x86_64-macos ]\n    symbols: [ %s ]\n...\n' "$path" "$(IFS=,; echo "$*")" > "$work/lib$name.tbd"
}
printf '.globl start\nstart: pushq $0\nmovq 8(%%rsp), %%rdi\nleaq 16(%%rsp), %%rsi\nandq $-16, %%rsp\ncall _main\nmovl %%eax, %%edi\ncall _exit\n' > "$work/start.s"
$zig -target x86_64-macos.10.13 -c -o "$work/start.o" "$work/start.s"
$zig -target x86_64-macos.10.13 -O2 -Wall -Wextra -Wno-format-nonliteral -fno-stack-protector -D_FORTIFY_SOURCE=0 -c -o "$work/ask.o" "$here/ask-apple.c"
undefined=$("${NM:-llvm-nm}" -u "$work/ask.o" | awk '{print $NF}')
library curl /usr/lib/libcurl.4.dylib $(grep '^_curl_' <<< "$undefined")
library CF /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation $(grep '^_CF' <<< "$undefined")
library IOKit /System/Library/Frameworks/IOKit.framework/Versions/A/IOKit $(grep '^_IO' <<< "$undefined")
library System /usr/lib/libSystem.B.dylib dyld_stub_binder _exit $(grep -v '^_curl_\|^_CF\|^_IO' <<< "$undefined")
"$ld" -arch x86_64 -platform_version macos 10.7 10.7 -no_new_main -e start -L"$work" -lSystem -lcurl -lCF -lIOKit -o "$out" "$work/start.o" "$work/ask.o" 2>&1 | grep -v "option '-F" || true
[ -s "$out" ]; echo "uses: $(grep -v '^_curl_\|^_CF\|^_IO' <<< "$undefined" | tr '\n' ' ')"
