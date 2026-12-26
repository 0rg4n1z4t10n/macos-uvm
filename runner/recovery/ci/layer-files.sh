#!/bin/bash
# layer-files.sh DIR OUT: what the runner image's layer holds (layer.sh with GIT=none, as `uvm build` makes it), one line
# per file with its mode, size and sha256, into OUT; fails on anything outside the layer's own folders or that looks like
# Apple's (a path under System, usr or Library, or a dyld cache).
set -euo pipefail
dir=$1 out=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
cd "$dir"
find . -mindepth 1 \( -type f -o -type l \) -print0 | sort -z | while IFS= read -r -d '' f; do
  f=${f#./}
  if [ -L "$f" ]; then printf 'link %s -> %s\n' "$f" "$(readlink "$f")"
  else printf '%s %s %s %s\n' "$(stat -c %a "$f")" "$(stat -c %s "$f")" "$(sha256sum "$f" | cut -c1-16)" "$f"; fi
done > "$out"
bad=$(awk '{print ($1 == "link") ? $2 : $4}' "$out" |
  grep -vE '^(actions-runner|tools|licenses)/|^jobs(\.d/[^/]+)?$|^uvm-layer\.json$|^(runner-env|run-job|uvm-run|job|services)\.sh$' |
  head -20 || true)
apple=$(awk '{print ($1 == "link") ? $2 : $4}' "$out" | grep -E '(^|/)(System|usr|Library)/|dyld_shared_cache|\.framework/' | head -20 || true)
echo "layer: $(grep -vc '^link' "$out") files, $(grep -c '^link' "$out") links, $(du -sh . | cut -f1)"
awk '{print ($1 == "link") ? $2 : $4}' "$out" | cut -d/ -f1-2 | sort | uniq -c | sort -rn | head -12
[ -z "$bad" ] || { echo "layer: outside its folders:"; echo "$bad"; exit 1; }
[ -z "$apple" ] || { echo "layer: looks like Apple's:"; echo "$apple"; exit 1; }
