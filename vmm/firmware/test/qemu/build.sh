#!/bin/bash
# Build a small QEMU (TCG, x86_64) with the uvm-bhyve device and the exits
# plugin, for testing BHYVE*.fd on Linux without KVM. Needs glib, pixman,
# ninja, gcc and python3. Usage: build.sh DIR (reuses DIR/src and DIR/build).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=${1:?usage: build.sh DIR}; mkdir -p "$dir/build"; dir=$(cd "$dir" && pwd)
[ -d "$dir/src" ] || git clone -q --depth 1 -b v9.2.4 https://github.com/qemu/qemu.git "$dir/src"
cp "$here/uvm-bhyve.c" "$dir/src/hw/i386/uvm-bhyve.c"
python3 - "$dir/src" <<'PY'
import sys, os
root = sys.argv[1]
def sub(path, pairs):
    p = os.path.join(root, path); s = open(p).read(); o = s
    for a, b in pairs:
        if b not in s:
            assert a in s, (path, a)
            s = s.replace(a, b, 1)
    if s != o:
        open(p, "w").write(s)
sub("hw/i386/meson.build", [("  'x86-cpu.c',\n", "  'x86-cpu.c',\n  'uvm-bhyve.c',\n")])
sub("target/i386/cpu.c", [
    ("        limit = 0x40000001;\n", "        limit = 0x40000010;\n"),
    ("            *eax = 0x40000001;\n", "            *eax = 0x40000010;\n"),
    ("    case 0x40000001:\n", """    case 0x40000010:
        *eax = getenv("UVM_TSC_KHZ") ? strtoul(getenv("UVM_TSC_KHZ"), NULL, 0) : 0;
        *ebx = *eax ? 1000000 : 0;
        *ecx = *edx = 0;
        break;
    case 0x40000001:
"""),
])
PY
cd "$dir/build"
[ -f build.ninja ] || ../src/configure --target-list=x86_64-softmmu --without-default-features \
  --enable-tcg --enable-system --enable-plugins --disable-werror >/dev/null
ninja qemu-system-x86_64
gcc -O2 -Wall -fPIC -shared -o exits.so "$here/exits.c" -I"$dir/src/include/qemu" $(pkg-config --cflags --libs glib-2.0)
