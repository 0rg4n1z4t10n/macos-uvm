#!/bin/bash
# Builds the kernel of macOS 11.7 (or 12.7, see ../12) from Apple's public source, with open stand-ins, on Linux.
# Usage: build.sh WORKDIR      Env: CCTOOLS (see ../../setup.sh), JOBS, EXTRA_PATCHES
#             RELEASE: the folder with sources.sh and xnu.patch, by default this one
# The kernel is at WORKDIR/kernel, its symbols at WORKDIR/kernel.dSYM.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) linux=$(cd "$(dirname "$0")/../.." && pwd -P)
release=$(cd "${RELEASE:-$here}" && pwd -P)
. "$release/sources.sh"
mkdir -p "$1"
work=$(cd "$1" && pwd -P)
: "${CCTOOLS:?prefix with the ld64_osx-64 and cctools_osx-64 packages of conda-forge}"
JOBS=${JOBS:-$(nproc)}
lx=$work/lx src=$work/lx/work/src obj=$work/obj root=$work/root tools=$work/tools
kinc=$root/usr/local/include/kernel klib=$root/usr/local/lib/kernel

IIG_TOOLS=28010c688caab7eb5400b9c98faa5b1e538e0108

run() {
	local log=$work/logs/$1.log start=$SECONDS
	shift
	mkdir -p "$work/logs"
	set +e
	(set -e; "$@") >"$log" 2>&1
	local status=$?
	set -e
	if [ $status != 0 ]; then
		grep -nE '(error|fatal):|\*\*\*|ld: |Undefined symbols' "$log" | grep -v 'unable to find utility' | head -40 >&2 || tail -40 "$log" >&2
		echo "build.sh: $1 failed, full log: $log" >&2
		exit 1
	fi
	echo "==> $(basename "$log" .log): $((SECONDS - start)) s" >&2
}

checkout() {
	local dir=$src/$1 url=$2 ref=$3 commit=$4
	[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$commit" ] && return
	rm -rf "$dir"
	git init -q "$dir"
	git -C "$dir" fetch -q --depth 1 "$url/$1.git" "$ref"
	[ "$(git -C "$dir" rev-parse 'FETCH_HEAD^{commit}')" = "$commit" ] || { echo "error: $1: $ref is not $commit"; return 1; }
	git -C "$dir" -c advice.detachedHead=false checkout -q "$commit"
}

fetch() {
	local name tag commit
	checkout iig-tools https://github.com/PureDarwin $IIG_TOOLS $IIG_TOOLS
	while read -r name tag commit; do
		checkout "$name" https://github.com/apple-oss-distributions "refs/tags/$tag" "$commit"
	done <<<"$sources"
}

# ../../setup.sh wants generated DriverKit files; this release makes its own, so it gets an empty folder.
stand_ins() {
	local empty=$work/no-iig/src/Kernel/xnu/iokit/DriverKit
	mkdir -p "$empty"
	touch "$empty"/none.{h,iig.cpp}
	"$linux/setup.sh" "$lx" "$work/no-iig"
	sed -i "s/echo 15\.5; exit/echo $sdk; exit/" "$lx/usrbin/xcrun"
	sed -i "s/macos15\.5/macos$sdk/" "$lx/tools/"{clang.real,cc}
	sed "s#@TOOLS@#$tools#" "$linux/old/10.15/iig.sh" >"$lx/tools/iig"
	chmod +x "$lx/tools/iig"
}

host_tools() {
	local mig=$src/bootstrap_cmds/migcom.tproj f files=()
	mkdir -p "$tools"/{bin,libexec,mig} "$root/usr/local/libexec" "$kinc" "$klib"
	c++ -std=c++17 -O2 -I"$src/iig-tools/include" "$src"/iig-tools/src/*.cpp -o "$tools/bin/iig"
	bison -y -d -o "$tools/mig/y.tab.c" "$mig/parser.y"
	flex -o "$tools/mig/lex.yy.c" "$mig/lexxer.l"
	for f in error global header mig routine server statement string type user utils; do files+=("$mig/$f.c"); done
	"$lx/tools/clang" -std=gnu11 -O2 -w -DMIG_VERSION="\"$MIG_TAG\"" -I"$mig" -I"$tools/mig" "$tools"/mig/*.c "${files[@]}" -o "$tools/libexec/migcom"
	install -m 0755 "$mig/mig.sh" "$tools/bin/mig"
	"$tools/bin/mig" -version
	install -m 0755 "$src/AvailabilityVersions/availability.pl" "$root/usr/local/libexec/"
	printf '#!/bin/bash\nexec "%s/bsd/sys/make_symbol_aliasing.sh" "%s" "$2"\n' "$src/xnu" "$root" >"$tools/bin/make_symbol_aliasing"
	chmod 0755 "$tools/bin/make_symbol_aliasing"
}

tree() {
	local p
	git -C "$src/xnu" reset -q --hard
	git -C "$src/xnu" clean -q -fdx
	"$here/prepare.sh" "$src/xnu" "$release"
	for p in ${EXTRA_PATCHES:-}; do git -C "$src/xnu" apply "$(realpath "$p")"; done
}

xnu_make() {
	# shellcheck disable=SC2016
	(cd "$src/xnu" && "$lx/env.sh" bash -c 'exec make "$@" $XNU_MAKE_ARGS' make -j"$JOBS" "$1" \
		SRCROOT="$src/xnu" OBJROOT="$2" SYMROOT="$2.sym" DSTROOT="$root" SDKROOT=macosx KDKROOT= SHELL=/bin/bash \
		TARGET_CONFIGS="RELEASE X86_64 NONE" RC_DARWIN_KERNEL_VERSION=$darwin \
		MIG="$tools/bin/mig" MIGCOM="$tools/libexec/migcom" MAKE_SYMBOL_ALIASING="$tools/bin/make_symbol_aliasing" \
		INCFLAGS_SDK="-I$kinc" LDFLAGS_KERNEL_SDK="-L$klib" DO_CTFMERGE=0 BUILD_LTO=0 BUILD_WERROR=0 VERBOSE=YES)
}

firehose() {
	local kfw=$root/System/Library/Frameworks/Kernel.framework/Versions/A o=$obj/firehose dispatch=$src/libdispatch
	mkdir -p "$o/include" "$kinc/os"
	cp "$lx/hostinc/TargetConditionals.h" "$o/include/"
	unifdef -DKERNEL=1 -DOS_FIREHOSE_SPI=1 -DOS_VOUCHER_ACTIVITY_SPI_TYPES=1 -UOS_VOUCHER_ACTIVITY_SPI \
		"$dispatch/os/firehose_buffer_private.h" >"$kinc/os/firehose_buffer_private.h" || [ $? = 1 ]
	"$lx/tools/clang" -arch x86_64 -c -Os -g -std=gnu11 -mkernel -nostdinc -DKERNEL=1 -DDISPATCH_USE_DTRACE=0 \
		-DOS_ATOMIC_CONFIG_MEMORY_ORDER_DEPENDENCY=1 -DOS_ATOMIC_CONFIG_STARVATION_FREE_ONLY=0 \
		-I"$dispatch" -I"$src/libplatform/private/os" -I"$kfw/PrivateHeaders" -I"$kfw/Headers" -I"$root/usr/local/include/firehose" -I"$o/include" -I"$src/xnu/EXTERNAL_HEADERS" \
		"$dispatch/src/firehose/firehose_buffer.c" -o "$o/firehose_buffer.o"
	rm -f "$klib/libfirehose_kernel.a"
	"$lx/tools/libtool" -static -o "$klib/libfirehose_kernel.a" "$o/firehose_buffer.o"
}

run fetch fetch
run stand-ins stand_ins
run host-tools host_tools
run tree tree
run headers xnu_make installhdrs "$obj/headers"
run firehose firehose
run kernel xnu_make all "$obj/$XNU_TAG"
# shellcheck disable=SC2086
"$linux/old/10.15/check.sh" "$work" $closed
rm -rf "$work"/kernel{,.dSYM}
cp -R "$obj/$XNU_TAG"/RELEASE_X86_64/kernel{,.dSYM} "$work/"
echo "KERNEL=$work/kernel"
