#!/bin/bash
# Usage: prepare.sh XNU    Adds our stand-ins to a checkout of xnu-6153.141.1 and takes out the headers that carry no open licence:
# all of EXTERNAL_HEADERS/corecrypto (ours take their place) and EXTERNAL_HEADERS/img4 (nothing needs them on x86_64).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) open=$(cd "$(dirname "$0")/../../open" && pwd -P) xnu=$1
cc=$xnu/EXTERNAL_HEADERS/corecrypto

rm -rf "$cc" "$xnu/EXTERNAL_HEADERS/img4"
mkdir "$cc"
cp "$open"/corecrypto/*.h "$cc/"
cp "$here"/corecrypto/*.h "$cc/"
cat "$cc/cc_priv.add.h" >>"$cc/cc_priv.h"
rm "$cc/cc_priv.add.h"

mkdir "$xnu"/{osfmk,bsd}/uvm
cp "$open/uvm_crypto.h" "$xnu/osfmk/uvm/"
cp "$open/uvm_crypto.h" "$xnu/bsd/uvm/"
head_of() {
	grep -q "$2" "$open/$1" || { echo "$1: no line with $2" >&2; exit 1; }
	sed "/$2/,\$d" "$open/$1"
}
{ head_of uvm_crypto.c '^#pragma mark Random numbers'; cat "$here/uvm/crypto_tail.c"; } >"$xnu/osfmk/uvm/uvm_crypto.c"
{ head_of uvm_prng.c '^static const struct cckprng_funcs'; cat "$here/uvm/prng_tail.c"; } >"$xnu/osfmk/uvm/uvm_prng.c"
head_of uvm_pthread.c '^STARTUP' >"$xnu/bsd/uvm/uvm_pthread.c"
cp "$here/uvm/uvm_calls.c" "$xnu/osfmk/uvm/"
cp "$here/uvm/uvm_start.c" "$xnu/bsd/uvm/"
cp "$here/uvm/uvm_platform.cpp" "$xnu/iokit/Kernel/"

for f in crypto prng calls; do printf 'osfmk/uvm/uvm_%s.c\tstandard\n' $f; done >>"$xnu/osfmk/conf/files"
for f in pthread start; do printf 'bsd/uvm/uvm_%s.c\tstandard\n' $f; done >>"$xnu/bsd/conf/files"
printf 'iokit/Kernel/uvm_platform.cpp\toptional iokitcpp\n' >>"$xnu/iokit/conf/files"
# macOS's sh is a bash.
grep -rlZ '^#! */bin/sh' "$xnu"/{bsd,config,iokit,libkern,osfmk,SETUP,san,makedefs} | xargs -0r sed -i '1s,/bin/sh,/bin/bash,'
git -C "$xnu" apply "$here/xnu.patch"
