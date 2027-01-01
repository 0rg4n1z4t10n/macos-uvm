#!/bin/bash
# across-pages.sh OUT: the kernel of across-pages.c, for uvm-vmm's -f multiboot,OUT
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d)
for x in S c; do
	clang -target x86_64-linux-gnu -ffreestanding -fno-pic -mno-red-zone -fno-stack-protector -O2 -Wall -Wextra -c "$here/across-pages.$x" -o "$work/$x.o"
done
ld.lld -m elf_x86_64 --no-pie -Ttext=0x200000 --image-base=0x100000 -e start -T <(echo 'SECTIONS { . = 0x200000; .all : { *(.text.start) *(.text*) *(.rodata*) *(.data*) *(COMMON) *(.bss*) } }') "$work/S.o" "$work/c.o" -o "$work/elf"
objcopy -O binary "$work/elf" "$1" 2> /dev/null || llvm-objcopy -O binary "$work/elf" "$1"
rm -r "$work"
