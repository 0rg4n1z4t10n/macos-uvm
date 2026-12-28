#!/bin/bash
# build.sh OUT: tests smc-keys on this Linux machine, then makes it for an Apple silicon Mac. ZIG: how to call zig (default python3's ziglang package).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/mach" "$work/lib" "$(dirname "$1")"
printf '#include <stdint.h>\ntypedef uint32_t mach_port_t, task_port_t; typedef int kern_return_t;\n#define KERN_SUCCESS 0\n#define MACH_PORT_NULL 0\n#define mach_task_self() 7\n' > "$work/mach/mach.h"
cc -Wall -Wextra -Werror -Wno-format-security -fsanitize=address,undefined -I "$work" -o "$work/test" "$here/test.c"
says() { # MAC EXIT LINE
  local said code=0
  rm -f "$work/keys"; said=$(MAC=$1 "$work/test" "$work/keys" 2>&1) || code=$?
  [ "$code" = "$2" ] && grep -qxF -- "$3" <<< "$said" && ! grep -qiE 'kk|6b6b|4b4b|1802201963' <<< "$said" || { echo "smc-keys with $1: exit $code"; echo "$said"; exit 1; }
}
says both 0 "This Mac gives both. They are in $work/keys, for this user only."
[ "$(cat "$work/keys")" = "$(printf 'k%.0s' {1..32}; printf 'K%.0s' {1..32})" ] && [ "$(stat -c '%a %s' "$work/keys")" = "600 64" ]
says both 0 "  OSK1: there, 32 bytes, can be read (call 0x0, SMC result 0x00)"
says both 0 "service AppleSMCKeysEndpoint: not opened (0xe00002c2)"
says none 1 "  OSK0: not there (call 0x0, SMC result 0x84)"
says first 1 "This Mac doesn't give both. Nothing was written."
says closed 1 "This Mac doesn't give both. Nothing was written."
says missing 1 "  AppleOtherSMC"
[ ! -e "$work/keys" ]
cp "$here/IOKit.tbd" "$work/lib/libIOKit.tbd"
${ZIG:-python3 -m ziglang} cc -target aarch64-macos.13.0 -O2 -s -Wall -Wextra -Wno-format-security -L "$work/lib" -lIOKit -o "$1" "$here/smc-keys.c"
echo "smc-keys: tested and built"
