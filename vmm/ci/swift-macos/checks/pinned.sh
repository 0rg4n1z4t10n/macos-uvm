#!/bin/bash
# pinned.sh WORK: compare.sh's first check, but with the Foundation that uvm gets from try.sh (its sources in WORK), built for Linux: the one that comes with Swift there is newer.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) from=$1 work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work" || exit 1
lib=$(dirname "$(dirname "$(realpath "$(command -v swiftc)")")")/lib/swift
mkdir -p lib/linux && find "$lib" "$lib/linux" -mindepth 1 -maxdepth 1 ! -name linux ! -name '*Foundation*' -printf '%p %P\n' | while read -r full name; do
  case $full in "$lib/linux/"*) ln -sfn "$full" "lib/linux/$name" ;; *) ln -sfn "$full" "lib/$name" ;; esac
done
shims=$from/foundation/Sources/_FoundationCShims
flags=(-resource-dir "$PWD/lib" -swift-version 5 -O -wmo -Xcc -D_GNU_SOURCE -I . -I "$shims/include" -enable-experimental-feature VariadicGenerics -enable-experimental-feature AccessLevelOnImport -disable-bridging-pch)
for n in 0.1 0.2 0.3 0.4; do for name in Preview Predicate PredicateRegex; do flags+=(-enable-experimental-feature "AvailabilityMacro=Foundation$name $n:macOS 15"); done; done
module() { # NAME FOLDER
  find "$2" -name '*.swift' -print0 | xargs -0 swiftc "${flags[@]}" -package-name foundation -parse-as-library -module-name "$1" -emit-module -emit-module-path "$1.swiftmodule" -c -o "$1.o" > "$1.txt" 2>&1 ||
    { echo "$1 doesn't build:"; grep 'error:' "$1.txt" | cut -c1-240 | sort -u | head -20; exit 1; }
}
for f in "$shims"/*.c; do clang -O2 -w -D_GNU_SOURCE -I"$shims/include" -c "$f" -o "shims-$(basename "$f" .c).o" || exit 1; done
module InternalCollectionsUtilities "$from/collections/Sources/InternalCollectionsUtilities"
module _RopeModule "$from/collections/Sources/RopeModule"
module OrderedCollections "$from/collections/Sources/OrderedCollections"
module FoundationEssentials "$from/foundation/Sources/FoundationEssentials"
mkdir small && for f in Values Text; do sed 's/^import Darwin$/import Glibc/' "$here/../foundation/$f.swift" > "small/$f.swift"; done
echo '@_exported import FoundationEssentials' > small/All.swift
module Small small
swiftc "${flags[@]}" -D OURS_ON_LINUX "$here/main.swift" ./*.o -o ours || exit 1
swiftc -swift-version 5 "$here/main.swift" -o real
ldd ours | grep Foundation
./ours > ours.txt || echo "ours ended with $?"
./real > real.txt || echo "the real one ended with $?"
diff real.txt ours.txt && echo "all $(wc -l < ours.txt) lines alike"
