#!/bin/bash
# Builds our own XNU with the open stand-ins of open/ on Linux.
# Usage: build.sh WORKDIR      Env: CCTOOLS (see setup.sh), PUREDARWIN (a checkout), EXTRA_PATCHES, JOBS
# The kernel is at WORKDIR/kernel, its symbols at WORKDIR/kernel.dSYM. Run it, don't publish it: see README.md.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
mkdir -p "$1"
work=$(cd "$1" && pwd -P)
[ -x "$work/lx/env.sh" ] || "$here/setup.sh" "$work/lx" "$PUREDARWIN"
run() { VARIANT=open JOBS=${JOBS:-$(nproc)} "$work/lx/env.sh" "$here/../build-xnu.sh" "$@"; }
run fetch deps headers
"$here/open/mkpatch.sh" "$work/lx/work/src/xnu" "$work/open.patch"
PATCHES="$work/open.patch ${EXTRA_PATCHES:-}" run kernel
out=$work/lx/work/variants/open/obj-lto0/RELEASE_X86_64
ln -sfn "$out/kernel" "$work/kernel"
ln -sfn "$out/kernel.dSYM" "$work/kernel.dSYM"
