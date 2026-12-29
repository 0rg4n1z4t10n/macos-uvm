#!/bin/bash
# check.sh [M1N1.bin ...]: src/first.c under emulation on Linux, with a stand-in for m1n1 and with each m1n1 named. UNICORN is the folder of the Python package "unicorn".
set -euo pipefail
cd "$(dirname "$0")/../.."
t=$(mktemp -d); u=${UNICORN:-$(python3 -c 'import os, unicorn; print(os.path.dirname(unicorn.__file__))')}
cp "$u"/lib/libunicorn.so.2 "$t/libunicorn.so.2"; ln -s libunicorn.so.2 "$t/libunicorn.so"
clang -O1 -Wall -o "$t/port" test/test_first.c src/first.c src/dt.c -lpthread; "$t/port"
clang -O1 -w -I"$u/include" -o "$t/run" test/first/run.c src/first.c src/loader.c src/dt.c -L"$t" -lunicorn -Wl,-rpath,"$t" -lpthread
for p in kernel stand-in; do
  clang --target=aarch64-none-elf -Os -ffreestanding -fno-builtin -mcmodel=tiny -mgeneral-regs-only -Wno-empty-body -c -o "$t/$p.o" test/first/$p.c
  ld.lld -nostdlib -e start -T <(echo 'SECTIONS { . = 0; .all : { *(.start) *(.text*) *(.rodata*) *(.data*) *(.bss*) } }') -o "$t/$p.elf" "$t/$p.o"
  llvm-objcopy -O binary "$t/$p.elf" "$t/$p.bin"
done
(head -c 2048 /dev/zero; cat "$t/stand-in.bin"; head -c 8192 /dev/zero) > "$t/image"
"$t/run" "$t/image" "$t/kernel.bin"
for f in "$@"; do for midr in "" ${MIDRS:-}; do echo "== $(basename "$f") ${midr:+with processor $midr}"; "$t/run" "$f" "$t/kernel.bin" $midr || bad=1; done; done
exit ${bad:-0}
