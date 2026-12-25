#!/bin/bash
# Usage: mkpatch.sh XNU OUT    Makes one patch that adds the files of this folder to an XNU checkout and to its build,
# and puts our corecrypto headers in the place of Apple's. OUT quotes Apple's headers: keep it on the machine.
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
mkdir -p "$t"/{a,b}/{EXTERNAL_HEADERS/corecrypto,osfmk/corecrypto,iokit}
cp "$xnu"/EXTERNAL_HEADERS/corecrypto/* "$t/a/EXTERNAL_HEADERS/corecrypto/"
cp "$here"/corecrypto/*.h "$t/b/EXTERNAL_HEADERS/corecrypto/"
for f in "$here"/corecrypto-internal/*.h; do [ -f "$xnu/osfmk/corecrypto/${f##*/}" ] || continue; cp "$xnu/osfmk/corecrypto/${f##*/}" "$t/a/osfmk/corecrypto/"; cp "$f" "$t/b/osfmk/corecrypto/"; done
cp "$xnu/iokit/KernelConfigTables.cpp" "$t/a/iokit/"
python3 -I - "$t" <<'E2'
import sys
s = open(sys.argv[1] + "/a/iokit/KernelConfigTables.cpp").read()
entry = "".join(f'    "{l}"\n' for l in ("   {", "     'IOClass'         = UVMPlatformExpert;", "     'IOProviderClass' = IOPlatformExpertDevice;", "     'IOProbeScore'    = 1000:32;", "   },"))
assert s.count('    "("\n') == 1
open(sys.argv[1] + "/b/iokit/KernelConfigTables.cpp", "w").write(s.replace('    "("\n', '    "("\n' + entry))
E2
sed 's/^\(# *RELEASE = .*[^ ]\) *\]/\1 mockfs ]/' "$xnu/config/MASTER.x86_64" >"$t/master"
cmp -s "$t/master" "$xnu/config/MASTER.x86_64" && { echo "MASTER.x86_64: no RELEASE line" >&2; exit 1; }
mkdir -p "$t"/{a,b}/config
cp "$xnu/config/MASTER.x86_64" "$t/a/config/"
mv "$t/master" "$t/b/config/MASTER.x86_64"
mkdir -p "$t"/{a,b}/bsd/miscfs/mockfs
cp "$xnu"/bsd/miscfs/mockfs/mockfs_{fsnode,vfsops}.c "$t/a/bsd/miscfs/mockfs/"
# XNU's own file allocates and frees the size of a pointer there.
sed 's/\(k[a-z]*_type(\)mockfs_fsnode_t,/\1struct mockfs_fsnode,/' "$t/a/bsd/miscfs/mockfs/mockfs_fsnode.c" >"$t/b/bsd/miscfs/mockfs/mockfs_fsnode.c"
# The device reports its base cut to 32 bits, which on x86_64 loses the kernel address: read through the device instead.
sed 's/\(mockfs_memory_backed = \)memdev_info.mi_mdev;/\1FALSE;/' "$t/a/bsd/miscfs/mockfs/mockfs_vfsops.c" >"$t/b/bsd/miscfs/mockfs/mockfs_vfsops.c"
for f in fsnode vfsops; do cmp -s "$t"/{a,b}"/bsd/miscfs/mockfs/mockfs_$f.c" && { echo "mockfs_$f.c: nothing to change" >&2; exit 1; }; done
export GIT_AUTHOR_NAME=uvm GIT_AUTHOR_EMAIL=uvm@localhost GIT_COMMITTER_NAME=uvm GIT_COMMITTER_EMAIL=uvm@localhost
git init -q "$t/a"
git -C "$t/a" add -A
git -C "$t/a" -c commit.gpgsign=false commit -q -m a
git --git-dir="$t/a/.git" --work-tree="$t/b" add -A
git -C "$t/a" diff --cached --no-renames >"$out"
