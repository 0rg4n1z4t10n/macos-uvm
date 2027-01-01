#!/bin/bash
# trace.sh OUT: builds trace.efi with gnu-efi
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(realpath "$1") w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
gcc ${TRACE_FLAGS:-} -O1 -Wall -I/usr/include/efi -I/usr/include/efi/x86_64 -DGNU_EFI_USE_MS_ABI -fpic -ffreestanding -fno-stack-protector -fno-stack-check -fshort-wchar -mno-red-zone -maccumulate-outgoing-args -c "$here/trace.c" -o "$w/trace.o"
lib=$(dirname "$(find /usr/lib -name crt0-efi-x86_64.o | head -1)")
ld -shared -Bsymbolic -L"$lib" -T"$lib/elf_x86_64_efi.lds" "$lib/crt0-efi-x86_64.o" "$w/trace.o" -o "$w/trace.so" -lgnuefi -lefi
objcopy -j .text -j .sdata -j .data -j .rodata -j .dynamic -j .dynsym -j .rel -j .rela -j '.rel.*' -j '.rela.*' -j .reloc --target efi-app-x86_64 --subsystem=10 "$w/trace.so" "$out"
