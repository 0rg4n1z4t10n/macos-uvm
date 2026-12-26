#!/bin/bash
# Usage: check.sh XNU BUILD [WORK]
# Checks these headers against Apple's. XNU is a source tree with Apple's headers, BUILD the object
# directory of a finished kernel build of that source (its *.o.json files hold the compiler flags).
# Neither is changed. WORK defaults to a temporary directory. JOBS sets the number of compilers (3).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
xnu=$(cd "${1:?the XNU source}" && pwd -P)
build=$(cd "${2:?the object directory of a finished build}" && pwd -P)
work=${3:-}
[ -n "$work" ] || { work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; }
mkdir -p "$work" && work=$(cd "$work" && pwd -P)
cc=${CC:-clang}
check() { python3 -I "$here/check/check.py" "$@"; }
status=0
step() { echo "== $1"; shift; "$@" || { status=1; echo "FAILED"; }; }

if grep -q UVM_CC_H "$xnu/EXTERNAL_HEADERS/corecrypto/cc.h"; then
	echo "$xnu already has the replacement headers" >&2
	exit 2
fi
rm -rf "$work"/{ours,o.apple,o.ours,swap}
cp -r --reflink=auto "$xnu" "$work/ours"
rm -rf "$work/ours/EXTERNAL_HEADERS/corecrypto"
mkdir "$work/ours/EXTERNAL_HEADERS/corecrypto"
cp "$here"/*.h "$work/ours/EXTERNAL_HEADERS/corecrypto/"
cp "$here"/../corecrypto-internal/*.h "$work/ours/osfmk/corecrypto/"

includes() {
	local missing=0 h
	for h in $(grep -rhoE --include='*.[chsS]' --include='*.cpp' --exclude-dir=tests '#[[:space:]]*include[[:space:]]*<corecrypto/\w+\.h>' "$work/ours" |
	    grep -oE '\w+\.h' | sort -u); do
		[ -f "$work/ours/EXTERNAL_HEADERS/corecrypto/$h" ] || { echo "missing: $h"; missing=1; }
	done
	[ $missing = 0 ] && echo "all resolve"
}
object_code() {
	check compile "$xnu" "$build" "$work/o.apple" "${JOBS:-3}" &&
	    check compile "$work/ours" "$build" "$work/o.ours" "${JOBS:-3}" &&
	    check objects "$work/o.apple" "$work/o.ours"
}
swaps() {
	local v tree f n names
	mkdir -p "$work/swap"
	for v in apple ours; do
		tree=$xnu
		[ $v = ours ] && tree=$work/ours
		mkdir -p "$work/swap/$v"
		ln -sfn "$tree/EXTERNAL_HEADERS/corecrypto" "$work/swap/$v/corecrypto"
		names=
		for n in ccdigest_final_64be ccmode_gcm_gf_mult ccmode_gcm_gf_mult_32 ccmode_gcm_gf_mult_64; do
			names="$names -D$n=${v}_$n"
		done
		for f in ccdigest_final_64be ccmode_gcm_gf_mult; do
			$cc -O2 -w $names -I"$work/swap/$v" -I"$tree/EXTERNAL_HEADERS/corecrypto" -c "$tree/osfmk/corecrypto/$f.c" -o "$work/swap/$v-$f.o" || return 1
		done
	done
	$cc -O2 -Wall -I"$work/swap/ours" "$here/check/swaptest.c" "$work"/swap/*.o -o "$work/swap/test" && "$work/swap/test"
}

step "includes" includes
step "layout, constants, prototypes and macros" check layout "$xnu" "$work/ours" "$build"
step "object code" object_code
step "byte order" swaps
step "similarity" check similar "$xnu" "$work/ours"
step "self-test of the shims" sh "$here/../selftest/run.sh" "$work/ours"
[ $status = 0 ] && echo "all checks passed" || echo "some checks failed"
exit $status
