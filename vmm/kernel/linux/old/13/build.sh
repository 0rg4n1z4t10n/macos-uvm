#!/bin/bash
# Builds the kernel of macOS 13.6 from Apple's public source, with open stand-ins, on Linux.
# Usage: build.sh WORKDIR      Env: CCTOOLS (see ../../setup.sh), JOBS, EXTRA_PATCHES
# The kernel is at WORKDIR/kernel, its symbols at WORKDIR/kernel.dSYM.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) linux=$(cd "$(dirname "$0")/../.." && pwd -P)
mkdir -p "$1"
work=$(cd "$1" && pwd -P)
: "${CCTOOLS:?prefix with the ld64_osx-64 and cctools_osx-64 packages of conda-forge}"
lx=$work/lx
run() { XNU_SOURCES=$here/sources.sh VARIANT=open JOBS=${JOBS:-$(nproc)} "$lx/env.sh" "$linux/../build-xnu.sh" "$@"; }

"$linux/old/common/setup.sh" "$lx" "$work/iig-tools" 13.3
run fetch deps
# mach/message.h asks for Availability.h, and only libfirehose_kernel's build doesn't look where XNU keeps it.
mkdir -p "$lx/work/root/usr/local/include/os"
cp "$lx/work/src/xnu/EXTERNAL_HEADERS"/Availability*.h "$lx/work/root/usr/local/include/os/"
run headers
"$linux/open/mkpatch.sh" "$lx/work/src/xnu" "$work/open.patch"
"$here/prepare.sh" "$lx/work/src/xnu" "$work/open.patch" "$work/13.patch"
PATCHES="$work/13.patch ${EXTRA_PATCHES:-}" run kernel
out=$lx/work/variants/open/obj-lto0/RELEASE_X86_64
"$linux/old/common/check.sh" "$work" "$lx/work/variants/open/xnu" "$out"
rm -rf "$work"/kernel{,.dSYM}
cp -R "$out"/kernel{,.dSYM} "$work/"
echo "KERNEL=$work/kernel"
