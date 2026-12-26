#!/bin/bash
# parts.sh OUT KEY NAME...: programs that only a Mac can build so far, from an earlier build of ours: uvm-init and uvm-net are arm64e, uvm-base-key is Swift.
# KEY is a checksum of their sources. linux/parts says for which one the kept programs were built, and by which commit of a vmm-logs branch.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$1 key=$2; shift 2
read -r _ commit sum _ < <(grep "^$key " "$here/parts") || { echo "linux/parts has no $* for these sources ($key): a Mac has to build them once" >&2; exit 1; }
git -C "$here" cat-file -e "$commit^{commit}" 2> /dev/null || git -C "$here" fetch -q --depth 1 origin "$commit"
for n in "$@"; do git -C "$here" show "$commit:$n" > "$out/$n"; chmod 755 "$out/$n"; done
[ "$(cd "$out" && cat "$@" | sha256sum | cut -d' ' -f1)" = "$sum" ] || { echo "$*: not what linux/parts names" >&2; exit 1; }
