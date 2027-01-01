#!/bin/bash
# build.sh OUT: tests smc-keys on this Linux machine, then makes it for an Apple silicon Mac. ZIG: how to call zig (default python3's ziglang package).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/mach" "$work/lib" "$(dirname "$1")"
printf '#include <stdint.h>\ntypedef uint32_t mach_port_t, task_port_t; typedef int kern_return_t;\n#define KERN_SUCCESS 0\n#define MACH_PORT_NULL 0\n#define mach_task_self() 7\n' > "$work/mach/mach.h"
cc -Wall -Wextra -Werror -Wno-format-security -fsanitize=address,undefined -I "$work" -o "$work/test" "$here/test.c"
us=$([ "$(id -u)" = 0 ] && echo root || echo a user)
says() { # MAC EXIT LINE
  local said code=0
  [ -n "${KEEP:-}" ] || rm -f "$work/keys"; said=$(MAC=$1 "$work/test" "$work/keys" 2>&1) || code=$?
  [ "$code" = "$2" ] && grep -qxF -- "${3/asked as USER/asked as $us}" <<< "$said" && ! grep -qiE 'kk|6b6b|4b4b|1802201963' <<< "$said" || { echo "smc-keys with $1: exit $code"; echo "$said"; exit 1; }
}
says both 0 "This Mac gives both. They are in $work/keys, for this user only."
[ "$(cat "$work/keys")" = "$(printf 'k%.0s' {1..32}; printf 'K%.0s' {1..32})" ] && [ "$(stat -c '%a %s' "$work/keys")" = "600 64" ]
says both 0 "  OSK1: described, 32 bytes, read (call 0x0, SMC result 0x00)"
KEEP=1 says both 0 "This Mac gives both. $work/keys is there already and holds the same. It wasn't changed."
echo other > "$work/keys"
KEEP=1 says both 1 "This Mac gives both. $work/keys is there already and holds something else. It wasn't changed."
[ "$(cat "$work/keys")" = other ]
says both 0 "service AppleSMCKeysEndpoint: not opened (0xe00002c2)"
says both 0 "  The SMC says it has 258 keys and names 201 of them; 1 begin with OSK"
says none 1 "  The SMC says it has 258 keys and names 201 of them; 0 begin with OSK"
says none 1 "  #KEY is on every Mac described: call 0x0, SMC result 0x00, size 4; read without that: call 0x0, SMC result 0x00"
says none 1 "  OSK0: asked for 16 bytes, type ch8*: not read (call 0x0, SMC result 0x84, size back 0, first half empty, second half empty)"
says hidden 0 "  OSK0: asked for 16 bytes, no type: read (call 0x0, SMC result 0x00, size back 32, first half filled, second half filled)"
says half 1 "  OSK1: asked for 32 bytes, no type: not read (call 0x0, SMC result 0x00, size back 32, first half filled, second half empty)"
says empty 1 "This Mac doesn't give both. Nothing was written. (asked as USER)"
says first 1 "This Mac doesn't give both. Nothing was written. (asked as USER)"
says closed 1 "This Mac doesn't give both. Nothing was written. (asked as USER)"
says missing 1 "  AppleOtherSMC"
[ ! -e "$work/keys" ]
cp "$here/IOKit.tbd" "$work/lib/libIOKit.tbd"
${ZIG:-python3 -m ziglang} cc -target aarch64-macos.13.0 -O2 -s -Wall -Wextra -Wno-format-security -L "$work/lib" -lIOKit -o "$1" "$here/smc-keys.c"
echo "smc-keys: tested and built"
