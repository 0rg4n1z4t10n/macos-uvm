#!/bin/bash
# apart.sh FUNCTIONS SEED LINKER OUT [PROGRAMS]: apart.c with eight programs of apart.py and what they give on this Intel machine
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d) linker=$(realpath "$3") out=$(realpath "$4") programs=${5:-8}
python3 "$here/apart.py" "$1" "$2" "$programs" > "$work/a.s"
cd "$work"
as a.s -o a.o
ld -Ttext 0 -e 0 a.o -o a.elf
objcopy -O binary -j .text a.elf apart.bin
for what in blob written entries; do echo "static const int ${what}[] = { $(nm a.elf | sort -k 3 | awk -v w="^_${what}[a-h]\$" '$3 ~ w { printf "0x%s, ", $1 }') };"; done > apart-places.h
clang -w -O1 -DFUNCTIONS="$1" -DPROGRAMS="$programs" -I. "$here/apart.c" -o here
./here > apart-expected.h
clang -target x86_64-apple-macos10.9 -ffreestanding -O2 -fno-stack-protector -fno-builtin -mno-red-zone -DFUNCTIONS="$1" -DPROGRAMS="$programs" -I. -c "$here/apart.c" -o guest.o
"$linker" -static -platform_version macos 10.9 10.9 -e start guest.o -o "$out"
rm -r "$work"
