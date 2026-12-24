#!/bin/bash
# firsts.sh BUILD [all]: a first build that only the Wayback Machine still has, checked by Apple's signature (compat/firsts.txt)
here=$(cd "$(dirname "$0")" && pwd)
url=$(awk -v b="$1" '$1 == b {print $2}' "$here/../firsts.txt")
[ -n "$url" ] || { echo "no address for $1"; exit 1; }
exec python3 -u "$here/pkgcheck.py" "$url" ${2:+"$2"}
