#!/bin/bash
# The VM mounts the disks beside the system's as they appear, so none of them may be meant for a folder that another one brings.
set -euo pipefail
base=${1:-$(dirname "$0")/../src/base.m}
places=$(grep -oE '\\"mount\\": \\"(/[^"\\]*|%@)' "$base" | sed 's/.*"//')
[ "$(grep -c '%@' <<< "$places")" = 1 ] # the two folders of frameworks
places=$(grep / <<< "$places"; printf '%s\n' /System/Library/Frameworks /System/Library/PrivateFrameworks)
for a in $places; do for b in $places; do case $b in "$a"/*) echo "$b lies in $a"; exit 1 ;; esac; done; done
echo "disks: ok, $(wc -w <<< "$places" | tr -d ' ') places"
