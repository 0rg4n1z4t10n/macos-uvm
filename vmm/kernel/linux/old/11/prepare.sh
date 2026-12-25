#!/bin/bash
# Usage: prepare.sh XNU RELEASE    Adds our stand-ins to a checkout of xnu-7195 or xnu-8020 and applies RELEASE/xnu.patch. Takes out the header
# folders that RELEASE/sources.sh names. Ours take the place of corecrypto; nothing needs the others on x86_64.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) open=$(cd "$(dirname "$0")/../../open" && pwd -P) older=$(cd "$(dirname "$0")/../10.15" && pwd -P)
xnu=$1 release=$(cd "$2" && pwd -P)
cc=$xnu/EXTERNAL_HEADERS/corecrypto
. "$release/sources.sh"

for f in $closed; do rm -rf "${xnu:?}/EXTERNAL_HEADERS/$f"; done
mkdir "$cc"
cp "$open"/corecrypto/*.h "$cc/"
cp "$older"/corecrypto/{cc_macros,cc_runtime_config,fipspost_trace}.h "$here"/corecrypto/*.h "$cc/"
cat "$older/corecrypto/cc_priv.add.h" >>"$cc/cc_priv.h"

mkdir "$xnu"/{osfmk,bsd}/uvm
cp "$open/uvm_crypto.h" "$xnu/osfmk/uvm/"
cp "$open/uvm_crypto.h" "$xnu/bsd/uvm/"
grep -q '^#pragma mark Random numbers' "$open/uvm_crypto.c"
{
	sed '/^#pragma mark Random numbers/,$d' "$open/uvm_crypto.c"
	cat "$older/uvm/crypto_tail.c"
	printf '\nSTARTUP(SYSCTL, STARTUP_RANK_LATE_NTH(0), uvm_crypto_register);\n'
} >"$xnu/osfmk/uvm/uvm_crypto.c"
cp "$open/uvm_prng.c" "$older/uvm/uvm_calls.c" "$xnu/osfmk/uvm/"
cp "$open/uvm_pthread.c" "$xnu/bsd/uvm/"
cp "$open/uvm_platform.cpp" "$here/uvm/uvm_resources.cpp" "$xnu/iokit/Kernel/"

for f in crypto prng calls; do printf 'osfmk/uvm/uvm_%s.c\tstandard\n' $f; done >>"$xnu/osfmk/conf/files"
printf 'bsd/uvm/uvm_pthread.c\tstandard\n' >>"$xnu/bsd/conf/files"
for f in platform resources; do printf 'iokit/Kernel/uvm_%s.cpp\toptional iokitcpp\n' $f; done >>"$xnu/iokit/conf/files"
# macOS's sh is a bash.
grep -rlZ '^#! */bin/sh' "$xnu"/{bsd,config,iokit,libkern,osfmk,SETUP,san,makedefs} | xargs -0r sed -i '1s,/bin/sh,/bin/bash,'
git -C "$xnu" apply "$release/xnu.patch"
