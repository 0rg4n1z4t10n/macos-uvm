#!/bin/bash
# How far uvm's Swift gets on Linux for macOS without Apple's SDK: Swift's own library for macOS, open source Foundation (its small half) and zig's headers for macOS.
set -uo pipefail
cd "$(dirname "$0")"
here=$PWD out=$1 work=${WORK:-/tmp/swift-macos} arch=x86_64
mkdir -p "$work" && cd "$work" || exit 1
version=$(swift --version 2>&1 | grep -oE 'Swift version [0-9.]+' | grep -oE '[0-9.]+$')
if [ ! -d lib ]; then
  curl -sSfL -o osx.pkg "https://download.swift.org/swift-$version-release/xcode/swift-$version-RELEASE/swift-$version-RELEASE-osx.pkg" || exit 1
  7z x -y -oxar osx.pkg > /dev/null
  mkdir root && gzip -dc "$(find xar -name Payload | head -1)" | (cd root && cpio -idm --quiet './usr/lib/swift/*' './usr/lib/clang/*')
  mkdir lib && mv root/usr/lib/swift lib/swift && mv root/usr/lib/clang lib/clang
  (cd lib/swift && find . -mindepth 1 -maxdepth 1 ! -name macosx ! -name shims ! -name clang ! -name apinotes ! -name module.modulemap -exec rm -rf {} +)
  rm -rf xar root osx.pkg
fi
du -sh lib
get() { # FOLDER URL TAG
  [ -d "$1" ] || git clone -q --depth 1 -b "$3" "$2" "$1" 2> /dev/null
}
get collections https://github.com/apple/swift-collections 1.1.4
get foundation https://github.com/swiftlang/swift-foundation swift-6.0.3-RELEASE
zig=$(python3 -c 'import os, ziglang; print(os.path.dirname(ziglang.__file__))')/lib/libc/include/any-macos-any
mkdir -p sdk/usr/lib modules
rm -rf sdk/usr/include && cp -R "$zig" sdk/usr/include && cp -R "$here/include/." sdk/usr/include/
swiftc=(swiftc -target "$arch-apple-macosx14.0" -sdk "$work/sdk" -resource-dir "$work/lib/swift" -I modules -I maps -I foundation/Sources/_FoundationCShims/include -swift-version 5 -O -wmo -parse-as-library -disable-bridging-pch)
mkdir -p maps/CYaml && echo "module CYaml { header \"$work/yams/Sources/CYaml/include/CYaml.h\" header \"$work/yams/Sources/CYaml/include/yaml.h\" export * }" > maps/CYaml/module.modulemap
for map in CUVMShims:uvm/Sources/CUVMShims; do
  mkdir -p "maps/${map%%:*}"
  echo "module ${map%%:*} { umbrella header \"$work/${map#*:}/include/${map%%:*}.h\" export * }" > "maps/${map%%:*}/module.modulemap"
done
module() { # NAME FLAGS... -- FILES: compile a module, say how many errors
  local name=$1 flags=() t=$SECONDS; shift
  while [ "$1" != -- ]; do flags+=("$1"); shift; done; shift
  rm -rf "flat/$name"; mkdir -p "flat/$name"
  find "$1" -name '*.swift' | while read -r f; do ln -s "$(realpath "$f")" "flat/$name/$(tr ' /' '__' <<< "${f#"$1"/}")"; done
  stamp=$( (cat "flat/$name"/*.swift; echo "${flags[*]} ${swiftc[*]}"; [ "$name" = Darwin ] && cat sdk/usr/include/{module.modulemap,darwin.h,darwin_shims.h}; cat modules/Darwin.stamp 2> /dev/null) | sha256sum)
  [ "$stamp" != "$(cat "modules/$name.stamp" 2> /dev/null)" ] || { echo "$name: as before"; return; }
  rm -f "modules/$name.stamp"
  "${swiftc[@]}" "${flags[@]}" -module-name "$name" -emit-module -emit-module-path "modules/$name.swiftmodule" -c "flat/$name"/*.swift -o "$name.o" > "$out/$name.txt" 2>&1
  local code=$?
  [ $code != 0 ] || echo "$stamp" > "modules/$name.stamp"
  echo "$name: exit $code, $(grep -c ': error:' "$out/$name.txt") errors, $((SECONDS - t)) s"
  grep ': error:' "$out/$name.txt" | sed -E 's/.*error: //' | sort | uniq -c | sort -rn | head -"${SHOW:-15}"
}
module Darwin -import-underlying-module -- "$here/overlay"
module os -- "$here/os"
c=collections/Sources
module InternalCollectionsUtilities -- $c/InternalCollectionsUtilities
module _RopeModule -- $c/RopeModule
module OrderedCollections -- $c/OrderedCollections
flags=(-enable-experimental-feature VariadicGenerics -enable-experimental-feature AccessLevelOnImport)
for n in 0.1 0.2 0.3 0.4; do flags+=(-enable-experimental-feature "AvailabilityMacro=FoundationPreview $n:macOS 13.3" -enable-experimental-feature "AvailabilityMacro=FoundationPredicate $n:macOS 14" -enable-experimental-feature "AvailabilityMacro=FoundationPredicateRegex $n:macOS 15"); done
module FoundationEssentials -package-name foundation "${flags[@]}" -disable-availability-checking \
  -- foundation/Sources/FoundationEssentials
module Foundation -- "$here/foundation"
module Crypto -- "$here/crypto"
tree=$(git -C "$here" rev-parse --show-toplevel) uvm=$(cat "$here/uvm")
git -C "$tree" fetch -q --depth 1 origin "$uvm" && rm -rf uvm && mkdir uvm && git -C "$tree" archive "$uvm" Sources Package.resolved | tar -xf - -C uvm
pin() { python3 -c 'import json, sys; print(next(p["state"]["version"] for p in json.load(open("uvm/Package.resolved"))["pins"] if p["identity"] == sys.argv[1]))' "$1"; }
get yams https://github.com/jpsim/Yams "$(pin yams)"
get arguments https://github.com/apple/swift-argument-parser "$(pin swift-argument-parser)"
module Yams -- yams/Sources/Yams
module ArgumentParserToolInfo -- arguments/Sources/ArgumentParserToolInfo
module ArgumentParser -package-name arguments -- arguments/Sources/ArgumentParser
mkdir -p yams-for-now && echo 'import FoundationEssentials
public struct YAMLDecoder { public init() {}; public func decode<T: Decodable>(_ type: T.Type = T.self, from text: String) throws -> T { fatalError() } }' > yams-for-now/Yams.swift
[ -f modules/Yams.stamp ] || module Yams -- yams-for-now
SHOW=100
module UVMCore -- uvm/Sources/UVMCore
