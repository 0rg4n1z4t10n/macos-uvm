#!/bin/bash
# build.sh OUT WORK: uvm-stubs for Intel Macs, on Linux. ZIG as programs.sh has it, LD64: Apple's linker, which writes what a library needs to go into a cache.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$2 zig=${ZIG:-python3 -m ziglang cc}
export SOURCE_DATE_EPOCH=0
echo 'const char uvm_empty = 0;' > "$work/empty.c"
$zig -target x86_64-macos.10.13 -O2 -c -o "$work/empty.o" "$work/empty.c"
printf -- '--- !tapi-tbd\ntbd-version: 4\ntargets: [ x86_64-macos ]\ninstall-name: /usr/lib/libSystem.B.dylib\nexports:\n  - targets: [ x86_64-macos ]\n    symbols: [ dyld_stub_binder ]\n...\n' > "$work/libSystem.tbd"
"${LD64:?}" -arch x86_64 -dylib -platform_version macos 10.13 10.13 -install_name "/usr/lib/$(printf '%0500d' 0).dylib" -compatibility_version 60000 -current_version 60000 -unexported_symbol _uvm_empty \
  -add_split_seg_info -o "$work/empty" "$work/empty.o" -L"$work" -lSystem 2> "$work/ld.txt" || { cat "$work/ld.txt"; exit 1; }
{ echo 'static unsigned char empty[] = {'; od -An -v -tx1 "$work/empty" | sed 's/ \(..\)/0x\1,/g'; echo '};'; echo 'static const unsigned empty_len = sizeof(empty);'; } > "$work/empty.h"
$zig -target x86_64-macos.10.13 -O2 -Wall -Wextra -I "$work" -o "$1" "$here/stubs.c"
