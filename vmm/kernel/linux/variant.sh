#!/bin/bash
# A second kernel with a few files changed, in a fraction of a full build.
# Usage: variant.sh WORKDIR NAME PATCH...    Env: JOBS
# WORKDIR is a finished build.sh; the result is WORKDIR/NAME/kernel with its symbols, ready for boot/bench.py.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(cd "$1" && pwd -P) name=$2
shift 2
tree=$work/lx/work/variants/open/xnu out=$work/lx/work/variants/open/obj-lto0/RELEASE_X86_64
patches=()
for p in "$@"; do patches+=("$(cd "$(dirname "$p")" && pwd -P)/${p##*/}"); done
build() {
	rm -f "$work/lx/work/stamps/kernel.open".*
	PATCHES="$work/open.patch" VARIANT=open JOBS=${JOBS:-$(nproc)} "$work/lx/env.sh" "$here/../build-xnu.sh" kernel
}
undo() {
	for ((i = ${#patches[@]} - 1; i >= 0; i--)); do git -C "$tree" apply -R "${patches[i]}"; done
	rm -f "$work/lx/work/stamps/kernel.open".*
}
git -C "$tree" apply "${patches[@]}"
trap undo EXIT
build
rm -rf "${work:?}/$name"
mkdir "$work/$name"
cp "$out/kernel" "$work/$name/"
cp -R "$out/kernel.dSYM" "$work/$name/"
