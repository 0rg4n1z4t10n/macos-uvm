#!/bin/bash
# Usage: build.sh OUT    Env: CCTOOLS (see ../setup.sh)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
"${CLANG:-clang}" -target x86_64-apple-macos15 -Os -fno-stack-protector -fno-builtin -ffreestanding -mno-red-zone -Wall -Wextra -c "$here/init.c" -o "$t/init.o"
"$(echo "$CCTOOLS"/bin/x86_64-apple-darwin*-ld)" -static -arch x86_64 -macos_version_min 15.0 -e start -o "$1" "$t/init.o"
