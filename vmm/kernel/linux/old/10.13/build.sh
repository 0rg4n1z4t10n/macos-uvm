#!/bin/bash
# Builds the public kernel of macOS 10.13.6 (x86_64, RELEASE) with our stand-ins for Apple's closed parts, on Linux.
# Usage: build.sh WORKDIR      Env: CCTOOLS (see ../../setup.sh), JOBS, FORCE=1 (build tools and headers again)
# The kernel is at WORKDIR/kernel, its symbols at WORKDIR/kernel.dSYM.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
linux=$(cd "$here/../.." && pwd -P)
work=$(mkdir -p "$1" && cd "$1" && pwd -P)
lx=$work/lx
export JOBS=${JOBS:-$(nproc)}

XNU="xnu xnu-4570.71.2 925687e1592f2ca08052622e35d1f61df4ad3c85"
MIG="bootstrap_cmds bootstrap_cmds-98 e6c167462b049415aecc67533e0e37a8de4b9508"
AVAILABILITY="AvailabilityVersions AvailabilityVersions-32.60.1 bd45d997a663175ed9c335a3ab61d6fa89907cfb"
DISPATCH="libdispatch libdispatch-913.60.2 a2b7cb29e20128002bc5478ea0bf715357409e14"
PLATFORM="libplatform libplatform-161.50.1 67b7698f05efea3f3cbffaec8da0025da3cb8713"
DATE="Fri Jun 22 05:53:14 UTC 2018"

say() { printf '==> %s\n' "$*" >&2; }

if [ -z "${UVM_INSIDE:-}" ]; then
	if [ ! -x "$lx/env.sh" ]; then
		# ../../setup.sh wants iig's output, which this release has no use for: give it one empty file.
		none=$work/no-iig/src/Kernel/xnu/iokit/DriverKit
		mkdir -p "$none"
		touch "$none/none.iig.cpp" "$none/none.h"
		"$linux/setup.sh" "$lx" "$work/no-iig"
		sed -i 's/15\.5/10.13/g; s/^echo 15\.7/echo 10.13/' "$lx"/tools/{cc,clang.real} "$lx"/usrbin/{xcrun,sw_vers}
	fi
	UVM_INSIDE=1 exec "$lx/env.sh" "$here/build.sh" "$work"
fi

src=$lx/work/src tools=$lx/work/tools logs=$lx/work/logs tree=$lx/work/xnu obj=$lx/work/xnu-4570.71.2-open
sdk=$(xcrun -sdk macosx -show-sdk-path)
mkdir -p "$src" "$tools"/{bin,libexec,mig,firehose/include} "$logs" "$sdk"/usr/{include,local/{include/{kernel/os,os/internal},lib/kernel,libexec}}

fetch() {
	local dir=$src/$1
	[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" != "$3" ] || return 0
	rm -rf "$dir"
	git init -q "$dir"
	git -C "$dir" fetch -q --depth 1 "https://github.com/apple-oss-distributions/$1.git" "refs/tags/$2"
	[ "$(git -C "$dir" rev-parse FETCH_HEAD^{commit})" = "$3" ] || { say "$2 is not commit $3"; exit 1; }
	git -C "$dir" -c advice.detachedHead=false checkout -q "$3"
}

logged() {
	local log=$logs/$1.log start=$SECONDS status
	shift
	set +e
	(set -e; "$@") >"$log" 2>&1
	status=$?
	set -e
	if [ "$status" != 0 ]; then
		grep -nE '(error|fatal):|\*\*\*|Undefined symbols' "$log" | grep -v '^[0-9]*:xcrun: ' | head -60 >&2 || true
		tail -10 "$log" >&2
		say "failed, full log: $log"
		exit 1
	fi
	say "${log##*/}: $((SECONDS - start)) s"
}

build_mig() {
	local mig=$src/bootstrap_cmds/migcom.tproj files=
	(cd "$tools/mig" && xcrun bison -y -d "$mig/parser.y" && M4=$(xcrun -find gm4) xcrun flex "$mig/lexxer.l")
	for f in error global header mig routine server statement string type user utils; do files+=" $mig/$f.c"; done
	# shellcheck disable=SC2086
	xcrun -sdk macosx clang -std=gnu11 -O2 -w -DMIG_VERSION='"98"' -I"$mig" -I"$tools/mig" "$tools"/mig/{y.tab,lex.yy}.c $files \
		-o "$tools/libexec/migcom"
	sed '1s,/bin/sh,/bin/bash,' "$mig/mig.sh" >"$tools/bin/mig"
	chmod +x "$tools/bin/mig"
}

xnu_make() {
	local target=$1 from=$2 to=$3 dst=$4
	mkdir -p "$to"
	# shellcheck disable=SC2086
	(cd "$from" && env -i PATH="$HOST_PATH:/usr/bin:/bin:/usr/sbin:/sbin" HOME="$HOME" USER="$(id -un)" LOGNAME="$(id -un)" LANG=C KERNEL_BUILD_DATE="$DATE" \
		make SHELL=/bin/bash -j"$JOBS" "$target" SRCROOT="$from" OBJROOT="$to" SYMROOT="$to.sym" DSTROOT="$dst" SDKROOT=macosx \
		TARGET_CONFIGS="RELEASE X86_64 NONE" MIG="$tools/bin/mig" MIGCOM="$tools/libexec/migcom" \
		DO_CTFMERGE=0 PYTHON=/bin/true BUILD_LTO=0 BUILD_WERROR=0 VERBOSE=YES \
		OTHER_CFLAGS="-fwrapv -fno-strict-aliasing -fno-delete-null-pointer-checks" $XNU_MAKE_ARGS)
}

build_libfirehose() {
	local from=$src/libdispatch to=$tools/firehose fw=$sdk/System/Library/Frameworks/Kernel.framework/Versions/A status=0
	xcrun unifdef -DKERNEL=1 -DOS_FIREHOSE_SPI=1 -DOS_VOUCHER_ACTIVITY_SPI_TYPES=1 -UOS_VOUCHER_ACTIVITY_SPI \
		"$from/os/firehose_buffer_private.h" >"$sdk/usr/local/include/kernel/os/firehose_buffer_private.h" || status=$?
	[ "$status" -le 1 ]
	cp "$sdk/usr/include/TargetConditionals.h" "$tree"/EXTERNAL_HEADERS/Availability*.h "$to/include/"
	cp "$src/libplatform/private/os/internal/atomic.h" "$sdk/usr/local/include/os/internal/"
	xcrun -sdk macosx clang -arch x86_64 -c -Os -g -std=gnu11 -mkernel -nostdinc -DKERNEL=1 -DDISPATCH_USE_DTRACE=0 \
		-I"$from" -I"$fw/PrivateHeaders" -I"$fw/Headers" -I"$sdk"/usr/local/include/{os,firehose} -I"$to/include" \
		"$from/src/firehose/firehose_buffer.c" -o "$to/firehose_buffer.o"
	rm -f "$sdk/usr/local/lib/kernel/libfirehose_kernel.a"
	xcrun libtool -static -o "$sdk/usr/local/lib/kernel/libfirehose_kernel.a" "$to/firehose_buffer.o"
}

line() { printf '%s\t%s\n' "$2" "$3" >>"$tree/$1/conf/files"; }

make_tree() {
	local open=$linux/open p
	[ -d "$tree" ] || { git -C "$src/xnu" worktree prune; git -C "$src/xnu" worktree add -q --detach "$tree" HEAD; }
	git -C "$tree" reset -q --hard
	git -C "$tree" clean -q -fdx
	(cd "$tree" && git ls-files '*.sh' | xargs sed -i '1s,^#! */bin/sh,#!/bin/bash,')
	rm "$tree"/EXTERNAL_HEADERS/corecrypto/*
	cp "$open"/corecrypto/*.h "$tree/EXTERNAL_HEADERS/corecrypto/"
	cp "$here"/corecrypto/*.h "$tree/EXTERNAL_HEADERS/corecrypto/"

	mkdir -p "$tree"/{osfmk,bsd}/uvm
	sed '/^#include <kern\/startup.h>$/d; /^#pragma mark Random numbers$/,$d' "$open/uvm_crypto.c" | cat - "$here/uvm_crypto_tail.c" \
		>"$tree/osfmk/uvm/uvm_crypto.c"
	cp "$here/uvm_pthread.c" "$tree/bsd/uvm/"
	cp "$here/uvm_platform.cpp" "$tree/iokit/Kernel/"
	for p in osfmk/uvm bsd/uvm iokit/Kernel; do cp "$open/uvm_crypto.h" "$tree/$p/"; done
	line osfmk osfmk/uvm/uvm_crypto.c standard
	line bsd bsd/uvm/uvm_pthread.c standard
	line iokit iokit/Kernel/uvm_platform.cpp "optional iokitcpp"

	sed -i '/^"("$/r /dev/stdin' "$tree/iokit/KernelConfigTables.cpp" <<-'TABLE'
		"   {     'IOClass' = UVMPlatformExpert; 'IOProviderClass' = IOPlatformExpertDevice; 'IOProbeScore' = 1000:32;   },"
		/* IOFindBSDRoot waits 30 s for the end of a match on IOResources, which never comes when no driver asks for one. */
		"   {     'IOClass' = IOService; 'IOProviderClass' = IOResources; 'IOResourceMatch' = IOBSD; 'IOMatchCategory' = UVMWaitsForBSD;   },"
	TABLE
	grep -q UVMPlatformExpert "$tree/iokit/KernelConfigTables.cpp"
	sed -i 's/^\(# *RELEASE = .*[^ ]\) *\]/\1 mockfs ]/' "$tree/config/MASTER.x86_64"
	grep -q '^# *RELEASE = .* mockfs ]' "$tree/config/MASTER.x86_64"
	git -C "$tree" apply "$here/xnu.patch"
}

# Fails when a header with the content of one of Apple's corecrypto headers was read by the compiler or lies where it could be.
check_headers() {
	local closed read_files found
	closed=$(git -C "$src/xnu" ls-tree -r HEAD EXTERNAL_HEADERS/corecrypto | awk '{print $3}' | sort -u)
	read_files=$(find "$obj" \( -name '*.d' -o -name '*.cpd' \) -exec cat {} + | tr -s ' \\' '\n' | sed 's/:$//' | grep '^/.*\.h$' | sort -u)
	found=$( (echo "$read_files"; find "$tree" "$sdk" "$lx/work/obj-headers" "$obj" -name '*.h' -type f) | git hash-object --no-filters --stdin-paths | sort -u |
		comm -12 - <(echo "$closed"))
	echo "$(wc -l <<<"$read_files") headers read, $(grep -c /EXTERNAL_HEADERS/corecrypto/ <<<"$read_files") of them ours for corecrypto, $(wc -l <<<"$closed") closed ones looked for, found: ${found:-none}"
	[ -n "$closed" ] && [ -z "$found" ]
}

fetch $XNU
fetch $MIG
fetch $AVAILABILITY
fetch $DISPATCH
fetch $PLATFORM
logged tree make_tree
if [ "${FORCE:-0}" = 1 ] || [ ! -f "$sdk/usr/local/lib/kernel/libfirehose_kernel.a" ]; then
	cp "$lx/hostinc/TargetConditionals.h" "$sdk/usr/include/"
	install -m 0755 "$src/AvailabilityVersions/availability.pl" "$sdk/usr/local/libexec/"
	logged mig build_mig
	logged headers xnu_make installhdrs "$tree" "$lx/work/obj-headers" "$sdk"
	logged libfirehose build_libfirehose
fi
logged kernel xnu_make all "$tree" "$obj" "$obj.dst"
logged check check_headers
rm -rf "$work"/kernel{,.dSYM}
cp -R "$obj"/RELEASE_X86_64/kernel{,.dSYM} "$work/"
