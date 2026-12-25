#!/bin/bash
# Builds xnu-2422.115.4 (macOS 10.9.5, Darwin 13.4.0) with our open stand-ins on Linux.
# Usage: build.sh WORKDIR      Env: CCTOOLS (see ../../setup.sh), JOBS, LLVM, EXTRA_PATCHES
# The kernel is at WORKDIR/kernel, its symbols at WORKDIR/kernel.dSYM.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) shared=$(cd "$(dirname "$0")/../.." && pwd -P)
work=$(mkdir -p "$1" && cd "$1" && pwd -P)
LLVM=${LLVM:-/usr/lib/llvm-18/bin} JOBS=${JOBS:-$(nproc)}
: "${CCTOOLS:?prefix with the ld64_osx-64 and cctools_osx-64 packages of conda-forge}"
OSS=https://github.com/apple-oss-distributions
lx=$work/lx src=$work/src tree=$work/xnu obj=$work/xnu-2422.115.4-uvm

die() { printf 'build: %s\n' "$*" >&2; exit 1; }

fetch() {
	local dir=$src/$1
	[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$3" ] && return
	rm -rf "$dir"
	git init -q "$dir"
	git -C "$dir" fetch -q --depth 1 "$OSS/$1.git" "refs/tags/$2"
	[ "$(git -C "$dir" rev-parse 'FETCH_HEAD^{commit}')" = "$3" ] || die "$2 is not commit $3"
	git -C "$dir" -c advice.detachedHead=false checkout -q FETCH_HEAD
}

tools() {
	local ld t f
	rm -rf "$lx"
	mkdir -p "$lx"
	cp -R "$shared/files/." "$lx/"
	grep -rl '@LX@' "$lx"/{tools,shim,usrbin,hostinc,hostinc2,pytools} | xargs sed -i "s#@LX@#$lx#g"
	ld=$(echo "$CCTOOLS"/bin/x86_64-apple-darwin*-ld)
	sed -i "s#@LD64@#$ld#" "$lx/tools/ld"
	sed -i "s#/usr/lib/llvm-18/bin#$LLVM#; s/macos15\.5/macos10.9/" "$lx"/tools/{clang,clang.real}
	sed -i 's/15\.5/10.9/g' "$lx/usrbin/xcrun"
	sed -i 's/15\.7/10.9/' "$lx/usrbin/sw_vers"
	printf '#include <sys/param.h>\n#include <sys/sysmacros.h>\n#undef HZ\n' >>"$lx/hostinc2/pre.h"
	ln -sf "${ld%ld}strip" "$lx/tools/strip"
	ln -sf "${ld%ld}nmedit" "$lx/tools/nmedit"
	ln -sf "$LLVM/llvm-libtool-darwin" "$lx/tools/libtool"
	for t in nm lipo; do ln -sf "$LLVM/llvm-$t" "$lx/tools/$t"; done
	ln -sf "$LLVM/dsymutil" "$lx/tools/dsymutil"
	for t in bison flex unifdef; do ln -sf "$(type -P $t)" "$lx/tools/$t"; done
	ln -sf "$(type -P m4)" "$lx/tools/gm4"
	ln -sf "$(type -P original-awk)" "$lx/shim/awk"
	# newvers.pl puts the date in the version: the source's, so that builds are alike
	printf '#!/bin/sh\necho Tue Sep 23 21:31:05 UTC 2014\n' >"$lx/shim/date"
	chmod +x "$lx/shim/date"
	ln -sfn "$src/xnu/osfmk/mach" "$lx/hostinc/mach"
	mkdir -p "$lx/hostinc"/{i386,libkern,sys/_types}
	for f in i386/types.h i386/_types.h libkern/OSByteOrder.h sys/appleapiopts.h sys/_types.h $(sed 's#^#sys/_types/#' "$shared/files/sys-types.txt"); do
		: >"$lx/hostinc/$f"
	done
}

mig() {
	local m=$src/bootstrap_cmds/migcom.tproj o=$work/mig
	rm -rf "$o"
	mkdir -p "$o"
	(cd "$o" && bison -y -d "$m/parser.y" && flex "$m/lexxer.l")
	"$LLVM/clang" -fblocks -std=gnu89 -w -O1 -D__DARWIN_C_LEVEL=900000 -include "$lx/hostinc/pre.h" -I"$lx/hostinc" -I"$m" -I"$o" \
		-DMIG_VERSION='"bootstrap_cmds-86"' "$o"/{y.tab,lex.yy}.c "$m"/{error,global,header,mig,routine,server,statement,string,type,user,utils}.c -o "$o/migcom"
	sed '1s#.*#\#!/bin/bash#' "$m/mig.sh" >"$o/mig"
	chmod 0755 "$o/mig"
}

prepare() {
	local want p
	want=$(cat "$here"/{build.sh,prepare.py,xnu.patch,*.c,*.cpp,corecrypto/*} "$shared"/open/{*.c,*.h,corecrypto/*.h} ${EXTRA_PATCHES:-} | sha256sum)
	[ "$(cat "$work/tree.stamp" 2>/dev/null)" = "$want" ] && return
	rm -rf "$tree" "$obj" "$work/tree.stamp"
	git -C "$src/xnu" archive --prefix=xnu/ HEAD | tar -x -C "$work"
	"$here/prepare.py" "$tree" "$shared/open"
	for p in ${EXTRA_PATCHES:-}; do patch -s -f -d "$tree" -p1 <"$p"; done
	printf '%s\n' "$want" >"$work/tree.stamp"
}

kernel() {
	mkdir -p "$obj"
	env -i PATH="$lx/usrbin:$lx/shim:/usr/bin:/bin" HOME="$HOME" LANG=C TMPDIR="${TMPDIR:-/tmp}" \
		make -C "$tree" SHELL=/bin/bash MAKEJOBS="-j$JOBS" "$@" \
		SRCROOT="$tree" OBJROOT="$obj" SYMROOT="$obj.sym" DSTROOT="$obj.dst" SDKROOT=macosx \
		TARGET_CONFIGS="RELEASE X86_64 NONE" MEMORY_SIZE=8589934592 \
		CC="$lx/tools/clang -std=gnu99" OTHER_CFLAGS="-fno-strict-aliasing -fwrapv -fno-delete-null-pointer-checks" OTHER_CXXFLAGS=-std=gnu++98 \
		XCRUN="$lx/usrbin/xcrun" MIG="$work/mig/mig" MIGCOM="$work/mig/migcom" MIGCC="$lx/tools/clang" \
		HOST_CC="$lx/tools/hostcc" HOST_CODESIGN=/bin/true CTFCONVERT=/bin/true CTFMERGE=/bin/true CTFINSERT=/bin/true CTFSCRUB=/bin/true \
		DO_CTFCONVERT=0 DO_CTFMERGE=0 DO_CTFMACHO=0 CWARNFLAGS=-w CXXWARNFLAGS=-w PLUTIL="$lx/usrbin/plutil" VERBOSE="${VERBOSE:-NO}"
}

fetch xnu xnu-2422.115.4 d2a0abf2ede8152c5a107fe51e032c1193d2015b
fetch bootstrap_cmds bootstrap_cmds-86 541e8e7e0aba71c0db3257026567b2c6fd315df1
[ -x "$lx/tools/lipo" ] || tools
[ -x "$work/mig/migcom" ] || mig
prepare
kernel build >"$work/kernel.log" 2>&1 || { grep -nE 'error:|\*\*\*|ld: |Undefined symbols' "$work/kernel.log" | head -40 >&2; die "failed, full log: $work/kernel.log"; }
rm -rf "$work"/kernel{,.dSYM}
cp "$obj/RELEASE_X86_64/mach_kernel" "$work/kernel"
cp -R "$obj/RELEASE_X86_64/mach_kernel.sys.dSYM" "$work/kernel.dSYM"
mv "$work/kernel.dSYM/Contents/Resources/DWARF/mach_kernel.sys" "$work/kernel.dSYM/Contents/Resources/DWARF/kernel"
echo "$work/kernel"
