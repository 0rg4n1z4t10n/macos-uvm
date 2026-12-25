#!/bin/bash
# Builds the kernel of macOS 14.6 from Apple's public source, with open stand-ins, on Linux.
# Usage: build.sh WORKDIR      Env: CCTOOLS (see ../../setup.sh), JOBS, EXTRA_PATCHES
# The kernel is at WORKDIR/kernel, its symbols at WORKDIR/kernel.dSYM.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) linux=$(cd "$(dirname "$0")/../.." && pwd -P)
mkdir -p "$1"
work=$(cd "$1" && pwd -P)
: "${CCTOOLS:?prefix with the ld64_osx-64 and cctools_osx-64 packages of conda-forge}"
lx=$work/lx
run() { XNU_SOURCES=$here/sources.sh VARIANT=open JOBS=${JOBS:-$(nproc)} "$lx/env.sh" "$linux/../build-xnu.sh" "$@"; }

"$linux/old/common/setup.sh" "$lx" "$work/iig-tools" 14.5
xnu=$lx/work/src/xnu
# Headers that DriverKit shares with the kernel: links in Apple's tree, copies in 15.6, missing in this one.
shared() {
	local from=$xnu/$1 to=$xnu/iokit/DriverKit/${2#.} f
	shift 2
	for f in "$@"; do cp "$from/$f" "$to/"; done
}
run fetch
shared iokit/IOKit . IOKernelReportStructs.h IOKitKeys.h IORPC.h IOReportTypes.h IOReturn.h IOTypes.h
shared libkern/libkern/c++ . OSBounded{Array,ArrayRef,Ptr,PtrFwd}.h bounded_{array,array_ref,ptr,ptr_fwd}.h safe_allocation.h
shared libkern/libkern/crypto crypto aes.h md5.h sha1.h sha2.h
shared osfmk/kern . macro_help.h
cp "$xnu/osfmk/kern/queue.h" "$xnu/iokit/DriverKit/queue_implementation.h"
git -C "$xnu" add -A iokit/DriverKit
git -C "$xnu" diff --cached >"$work/shared.patch"
git -C "$xnu" reset -q
run deps headers
"$linux/open/mkpatch.sh" "$xnu" "$work/open.patch"
PATCHES="$work/shared.patch $work/open.patch ${EXTRA_PATCHES:-}" run kernel
out=$lx/work/variants/open/obj-lto0/RELEASE_X86_64
"$linux/old/common/check.sh" "$work" "$lx/work/variants/open/xnu" "$out"
rm -rf "$work"/kernel{,.dSYM}
cp -R "$out"/kernel{,.dSYM} "$work/"
echo "KERNEL=$work/kernel"
