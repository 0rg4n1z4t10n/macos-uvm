#!/bin/bash
# Usage: mkpatch.sh XNU OUT    Makes one patch that adds the files of this folder to an XNU checkout and to its build.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) xnu=$1 out=$2 t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
add() { mkdir -p "$t/b/$(dirname "$2")"; cp "$here/$1" "$t/b/$2"; }
line() {
	mkdir -p "$t"/{a,b}/"$1"/conf
	[ -f "$t/a/$1/conf/files" ] || { cp "$xnu/$1/conf/files" "$t/a/$1/conf/"; cp "$xnu/$1/conf/files" "$t/b/$1/conf/"; }
	printf '%s\t%s\n' "$2" "$3" >>"$t/b/$1/conf/files"
}
mkdir -p "$t"/{a,b}
for f in uvm_crypto uvm_prng; do add $f.c osfmk/uvm/$f.c; line osfmk osfmk/uvm/$f.c standard; done
for f in uvm_pthread uvm_trust; do add $f.c bsd/uvm/$f.c; line bsd bsd/uvm/$f.c standard; done
add uvm_crypto.h osfmk/uvm/uvm_crypto.h
add uvm_crypto.h bsd/uvm/uvm_crypto.h
add uvm_platform.cpp iokit/Kernel/uvm_platform.cpp
line iokit iokit/Kernel/uvm_platform.cpp "optional iokitcpp"
mkdir -p "$t"/{a,b}/iokit
cp "$xnu/iokit/KernelConfigTables.cpp" "$t/a/iokit/"
python3 -I - "$t" <<'E2'
import sys
s = open(sys.argv[1] + "/a/iokit/KernelConfigTables.cpp").read()
entry = "".join(f'    "{l}"\n' for l in ("   {", "     'IOClass'         = UVMPlatformExpert;", "     'IOProviderClass' = IOPlatformExpertDevice;", "     'IOProbeScore'    = 1000:32;", "   },"))
assert s.count('    "("\n') == 1
open(sys.argv[1] + "/b/iokit/KernelConfigTables.cpp", "w").write(s.replace('    "("\n', '    "("\n' + entry))
E2
(cd "$t" && git diff --no-index --no-color a b >patch) || true
sed -E 's#^(diff --git a/)a/(.*) b/b/#\1\2 b/#; s#^--- a/a/#--- a/#; s#^\+\+\+ b/b/#+++ b/#; s#^(diff --git a/)b/(.*) b/b/#\1\2 b/#' "$t/patch" >"$out"
