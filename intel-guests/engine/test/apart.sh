#!/bin/bash
# apart.sh FUNCTIONS SEED LINKER OUT: apart.c with two programs of apart.py and what they give on this Intel machine
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d) linker=$(realpath "$3") out=$(realpath "$4")
python3 "$here/apart.py" "$1" "$2" > "$work/a.s"
cd "$work"
as a.s -o a.o
ld -Ttext 0 -e 0 a.o -o a.elf
objcopy -O binary -j .text a.elf apart.bin
nm a.elf | awk '$3 ~ /^_(blob|written|entries)[ab]$/ { print "#define", toupper(substr($3, 2)), "0x" $1 }' > apart-places.h
clang -w -O1 -DFUNCTIONS="$1" -I. "$here/apart.c" -o here
./here > apart-expected.h
clang -target x86_64-apple-macos10.9 -ffreestanding -O2 -fno-stack-protector -fno-builtin -mno-red-zone -DFUNCTIONS="$1" -I. -c "$here/apart.c" -o guest.o
"$linker" -static -platform_version macos 10.9 10.9 -e start guest.o -o "$out"
rm -r "$work"
