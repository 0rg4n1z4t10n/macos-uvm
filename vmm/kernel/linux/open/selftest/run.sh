#!/bin/sh
# Usage: run.sh XNU
# Builds and runs the self-tests: the shims on their own, then behind XNU's own wrappers.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xnu=${1:?the XNU source}
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
mkdir -p "$out/inc/libkern" "$out/inc/kern" "$out/inc/sys" "$out/inc/i386"
ln -s "$xnu/EXTERNAL_HEADERS/corecrypto" "$out/inc/corecrypto"
ln -s "$xnu/libkern/libkern/crypto" "$out/inc/libkern/crypto"
for h in kern/assert.h kern/debug.h libkern/libkern.h libkern/section_keywords.h libkern/OSAtomic.h sys/systm.h i386/cpuid.h; do
	echo '#include "selftest_shim.h"' > "$out/inc/$h"
done
wrappers=
for w in md5 sha1 sha2 aes aesxts chacha20poly1305 rand; do
	wrappers="$wrappers $xnu/libkern/crypto/corecrypto_$w.c"
done
strict="-Wall -Wextra -Wno-unused-parameter -Wno-unknown-pragmas"
for variant in "clang -O2" "clang -O1 -fsanitize=undefined -fsanitize-trap=undefined" \
    "${ASAN_CC:-gcc} -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all"; do
	cc="$variant -std=gnu11 -DUVM_SELFTEST -I$here -idirafter $out/inc"
	echo "== $variant"
	$cc $strict "$here/selftest.c" "$here/../uvm_crypto.c" "$here/../uvm_prng.c" -o "$out/selftest"
	"$out/selftest"
	$cc '-D_Pragma(x)=' -DKERNEL -DXNU_KERNEL_PRIVATE -DCRYPTO_SHA2 -w -I"$xnu/EXTERNAL_HEADERS/corecrypto" \
	    -include "$here/selftest_shim.h" "$here/wrappertest.c" "$here/../uvm_crypto.c" "$here/../uvm_prng.c" \
	    $wrappers "$xnu/libkern/crypto/register_crypto.c" "$xnu/osfmk/corecrypto/cccbc.c" \
	    "$xnu/osfmk/corecrypto/ccgcm.c" "$xnu/osfmk/corecrypto/cc_clear.c" -o "$out/wrappertest"
	"$out/wrappertest"
done
