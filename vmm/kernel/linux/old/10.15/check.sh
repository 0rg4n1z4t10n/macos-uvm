#!/bin/bash
# Usage: check.sh WORKDIR [FOLDER...]    Fails when the compiler read, in the build of build.sh, a file with the content of one of the headers without
# an open licence: by the dependency files it wrote, and by content anywhere in the source tree and in the installed headers.
# FOLDER: the folders of EXTERNAL_HEADERS that hold them, by default those of 10.15.
set -euo pipefail
work=$(cd "$1" && pwd -P) xnu=$(cd "$1/lx/work/src/xnu" && pwd -P)
shift
[ $# -gt 0 ] || set -- corecrypto img4
closed=$(git -C "$xnu" ls-tree -r HEAD "${@/#/EXTERNAL_HEADERS/}" | awk '{print $3}' | sort -u)
[ "$(wc -l <<<"$closed")" -gt 30 ]
same() { xargs -r -d '\n' git hash-object --no-filters -- | sort -u | comm -12 - <(echo "$closed"); }
deps=$(find "$work/obj" \( -name '*.d' -o -name '*.cpd' \) -type f)
read_files=$(cd "$work"/obj/xnu-*[0-9]/RELEASE_X86_64 && cat $deps | tr -s ' \\' '\n' | sed 's/:$//' | sort -u | grep '\.\(h\|iig\)$' | xargs -r -d '\n' ls -d 2>/dev/null || true)
[ -z "$(same <<<"$read_files")" ] || { echo "check.sh: the compiler read a closed header" >&2; exit 1; }
[ -z "$(find "$xnu" "$work/root" "$work/obj" -name .git -prune -o -type f -name '*.h' -print | same)" ] || { echo "check.sh: a closed header is in the tree" >&2; exit 1; }
echo "==> check: $(wc -l <<<"$deps") dependency files, $(wc -l <<<"$read_files") headers read, $(grep -c /corecrypto/ <<<"$read_files") of them our corecrypto, none of the $(wc -l <<<"$closed") closed ones" >&2
