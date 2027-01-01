#!/bin/bash
# flags.sh FUNCTIONS SEED LINKER OUT: flags.c with FUNCTIONS of flags.py and what they give on this Intel machine
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d)
guest=(clang -target x86_64-apple-macos10.9 -ffreestanding -O2 -fno-stack-protector -fno-builtin -mno-red-zone "-DFUNCTIONS=$1" -I"$work" -c)
python3 "$here/flags.py" "$1" "$2" > "$work/functions.s"
clang -w -O1 "-DFUNCTIONS=$1" "$here/flags.c" "$work/functions.s" -o "$work/here"
"$work/here" > "$work/flags-expected.h"
"${guest[@]}" "$here/flags.c" -o "$work/flags.o"
"${guest[@]}" "$work/functions.s" -o "$work/functions.o" 2> /dev/null
"$3" -static -platform_version macos 10.9 10.9 -e start "$work/flags.o" "$work/functions.o" -o "$4"
rm -r "$work"
