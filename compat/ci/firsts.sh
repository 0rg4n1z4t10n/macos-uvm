#!/bin/bash
# firsts.sh [all]: the first builds that only the Wayback Machine still has, checked by Apple's signature (compat/firsts.txt)
here=$(cd "$(dirname "$0")" && pwd) failed=0
while read -r build url; do
  [ -n "$build" ] || continue
  echo "== $build"; python3 -u "$here/pkgcheck.py" "$url" "$@" || failed=1
done < "$here/../firsts.txt"
exit $failed
