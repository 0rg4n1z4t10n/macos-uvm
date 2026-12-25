#!/bin/bash
# Usage: check.sh WORKDIR TREE OBJ    Fails when the compiler read, in the build OBJ of the source tree TREE, a file with the content of one of
# the headers that have only corecrypto's licence for internal use, by the dependency files it wrote, or when one is still in the tree.
# The headers installed for the build are looked at too. TREE's last commit is Apple's.
set -euo pipefail
work=$(cd "$1" && pwd -P) tree=$(cd "$2" && pwd -P) obj=$(cd "$3" && pwd -P)
closed=$(git -C "$tree" ls-tree -r HEAD EXTERNAL_HEADERS/corecrypto osfmk/corecrypto | while read -r _ _ blob name; do
	text=$(git -C "$tree" cat-file blob "$blob")
	if grep -q 'Internal Use License' <<<"$text" && ! grep -q 'APPLE_OSREFERENCE_LICENSE' <<<"$text"; then echo "$blob"; fi
done | sort -u)
[ "$(wc -l <<<"$closed")" -gt 30 ]
same() { xargs -r -d '\n' git hash-object --no-filters -- | sort -u | comm -12 - <(echo "$closed"); }
deps=$(find "$obj" \( -name '*.d' -o -name '*.cpd' \) -type f)
read_files=$(cd "$obj" && cat $deps | tr -s ' \\' '\n' | sed 's/:$//' | sort -u | grep '\.\(h\|iig\)$' | xargs -r -d '\n' ls -d 2>/dev/null || true)
[ -z "$(same <<<"$read_files")" ] || { echo "check.sh: the compiler read a closed header" >&2; exit 1; }
[ -z "$(find "$tree" "$work/lx/work/root" "$obj" -name .git -prune -o -type f -name '*.h' -print | same)" ] || { echo "check.sh: a closed header is in the tree" >&2; exit 1; }
echo "==> check: $(wc -l <<<"$deps") dependency files, $(wc -l <<<"$read_files") headers read, $(grep -c /corecrypto/ <<<"$read_files") of them corecrypto's, none of the $(wc -l <<<"$closed") closed ones" >&2
