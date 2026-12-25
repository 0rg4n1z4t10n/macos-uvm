#!/bin/bash
# Usage: prepare.sh XNU PATCH OUT    Makes one patch of ../../open/mkpatch.sh's PATCH and what xnu-8796.141.3 needs besides.
# OUT quotes Apple's headers, as PATCH does: keep it on the machine.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) older=$(cd "$(dirname "$0")/../10.15" && pwd -P) xnu=$1 patch=$2 out=$3 t=$(mktemp -d)
trap 'git -C "$xnu" worktree remove --force "$t/xnu"; rm -rf "$t"' EXIT
git -C "$xnu" worktree add -q --detach "$t/xnu" HEAD
git -C "$t/xnu" apply "$patch"
cat "$older/corecrypto/cc_priv.add.h" >>"$t/xnu/EXTERNAL_HEADERS/corecrypto/cc_priv.h"
# Without cc_try_abort, which this release has in the open.
sed '/^void$/{N;/\ncc_try_abort(/{:a;N;/\n}$/!ba;N;d}}' "$older/uvm/uvm_calls.c" >"$t/xnu/osfmk/uvm/uvm_calls.c"
printf 'osfmk/uvm/uvm_calls.c\tstandard\n' >>"$t/xnu/osfmk/conf/files"
git -C "$t/xnu" apply "$here/xnu.patch"
git -C "$t/xnu" add -A
git -C "$t/xnu" diff --cached --no-renames >"$out"
