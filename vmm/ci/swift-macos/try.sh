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
swiftc=(swiftc -target "$arch-apple-macosx14.0" -sdk "$work/sdk" -resource-dir "$work/lib/swift" -I modules -I maps -I foundation/Sources/_FoundationCShims/include -swift-version 5 -O -wmo -disable-bridging-pch)
cc=(python3 -m ziglang cc -target "$arch-macos.14.0" -O2)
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
  "${swiftc[@]}" $([ -e "flat/$name/main.swift" ] || echo -parse-as-library) "${flags[@]}" -module-name "$name" $(case $name in uvm*|UVM*) ;; *) echo -module-abi-name "uvm_$name" ;; esac) -emit-module -emit-module-path "modules/$name.swiftmodule" -c "flat/$name"/*.swift -o "$name.o" > "$out/$name.txt" 2>&1
  local code=$?
  [ $code != 0 ] || echo "$stamp" > "modules/$name.stamp"
  echo "$name: exit $code, $(grep -c ': error:' "$out/$name.txt") errors, $((SECONDS - t)) s"
  [ $code != 0 ] || return 0
  grep ': error:' "$out/$name.txt" | cut -c1-260 | sort -u | head -"${SHOW:-60}"; [ -n "${GO_ON:-}" ] || exit 0
}
module Darwin -import-underlying-module -- "$here/overlay"
module os -- "$here/os"
c=collections/Sources
module InternalCollectionsUtilities -- $c/InternalCollectionsUtilities
module _RopeModule -- $c/RopeModule
module OrderedCollections -- $c/OrderedCollections
flags=(-enable-experimental-feature VariadicGenerics -enable-experimental-feature AccessLevelOnImport)
for n in 0.1 0.2 0.3 0.4; do flags+=(-enable-experimental-feature "AvailabilityMacro=FoundationPreview $n:macOS 13.3" -enable-experimental-feature "AvailabilityMacro=FoundationPredicate $n:macOS 14" -enable-experimental-feature "AvailabilityMacro=FoundationPredicateRegex $n:macOS 15"); done
sed -i "/^@_objcRuntimeName(/d" foundation/Sources/FoundationEssentials/*/*.swift
# This version's ISO 8601 calendar is in the half that needs ICU, and without it a property list with a date ends the program. The Gregorian one gives the same days since 1582.
sed -i 's/Calendar(identifier: .iso8601)/Calendar(identifier: .gregorian)/' foundation/Sources/FoundationEssentials/PropertyList/*.swift
# Apple's gives no URL for an empty text.
sed -i 's/guard let parseInfo = Parser.parse(urlString: string,/guard !string.isEmpty, let parseInfo = Parser.parse(urlString: string,/' foundation/Sources/FoundationEssentials/URL/URL.swift
module FoundationEssentials -package-name foundation "${flags[@]}" -disable-availability-checking \
  -- foundation/Sources/FoundationEssentials
module Foundation -- "$here/foundation"
module Compression -import-underlying-module -- "$here/compression"
module Crypto -- "$here/crypto"
module Security -- "$here/security"
tree=$(git -C "$here" rev-parse --show-toplevel) uvm=$(cat "$here/uvm")
git -C "$tree" fetch -q --depth 1 origin "$uvm" && rm -rf uvm && mkdir uvm && git -C "$tree" archive "$uvm" Sources Resources vmm/launcher Package.resolved | tar -xf - -C uvm
pin() { python3 -c 'import json, sys; print(next(p["state"]["version"] for p in json.load(open("uvm/Package.resolved"))["pins"] if p["identity"] == sys.argv[1]))' "$1"; }
get yams https://github.com/jpsim/Yams "$(pin yams)"
get arguments https://github.com/apple/swift-argument-parser "$(pin swift-argument-parser)"
rm -f yams/Sources/Yams/{Representer,Encoder,Emitter,RedundancyAliasingStrategy}.swift && cp "$here/yams/Reading.swift" yams/Sources/Yams
module Yams -DSWIFT_PACKAGE -- yams/Sources/Yams
module ArgumentParserToolInfo -- arguments/Sources/ArgumentParserToolInfo
module ArgumentParser -package-name arguments -- arguments/Sources/ArgumentParser
SHOW=100
sed -i -E 's/\(([[:alnum:]_.]+(\[[^]]*\])?) as NSString\)\.expandingTildeInPath/\1.withHomeForTilde/; s/\(([[:alnum:]_.]+(\[[^]]*\])?) as NSString\)\.lastPathComponent/\1.lastPathPart/' uvm/Sources/*/*.swift
module UVMCore -- uvm/Sources/UVMCore

mkdir -p c && rm -f c/*.o
i=0
for f in foundation/Sources/_FoundationCShims/*.c yams/Sources/CYaml/src/*.c uvm/Sources/CUVMShims/*.c "$here"/system/system.m; do
  i=$((i + 1))
  "${cc[@]}" -w -fobjc-arc -DYAML_DECLARE_STATIC -Ifoundation/Sources/_FoundationCShims/include -Iyams/Sources/CYaml/include -Iuvm/Sources/CUVMShims/include -I"$here/include" -c "$f" -o "c/$i.o" || exit 0
done
echo '.section __TEXT,__info_plist
.incbin "uvm/Resources/Info.plist"' > c/plist.s
mkdir -p bin && rm -f bin/*
find_lld() { find /usr/bin/ld64.lld* /usr/lib/llvm-*/bin/ld64.lld 2> /dev/null | tail -1; } # not the one that comes with Swift, which refuses macOS
[ -n "$(find_lld)" ] || { sudo apt-get update -qq && sudo apt-get install -y -qq lld > /dev/null; }
lld=$(find_lld) && "$lld" --version
libsystem=$(dirname "$(dirname "$zig")")/darwin
program() { # NAME MODULE FILE...: link a program with uvm's core and what that needs
  local name=$1 main=$2; shift 2
  [ -e "modules/$main.stamp" ] || return 0
  python3 "$here/stubs.py" stubs "$main.o" ./*.o c/*.o
  "$lld" -arch "$arch" -platform_version macos 14.0 15.0 -dead_strip -o "bin/$name" "$main.o" "$@" -L"$libsystem" -Lstubs -Fstubs -Llib/swift/macosx -lSystem -lswiftCore -lswift_Concurrency -lswift_StringProcessing \
    -framework Foundation -framework CoreFoundation -framework Security -lcompression -lobjc > "$out/link-$name.txt" 2>&1
  echo "link $name: exit $?"; sort -u "$out/link-$name.txt" | cut -c1-200 | head -50; ls -l "bin/$name"
  python3 "$here/metadata.py" "bin/$name" || rm -f "bin/$name"
  strings "bin/$name" | grep -E "^(/usr/lib|/System/Library|@rpath)/.*(dylib|Versions/./[A-Za-z]+)$" | sort -u | tr "\n" " "; echo
}
core=(UVMCore.o Yams.o Crypto.o Security.o Compression.o Foundation.o FoundationEssentials.o OrderedCollections.o _RopeModule.o InternalCollectionsUtilities.o os.o Darwin.o c/*.o)
GO_ON=1
module uvm_agent -- uvm/Sources/uvm-agent
program uvm-agent uvm_agent "${core[@]}"
module uvm_vmm -- uvm/vmm/launcher
program uvm-vmm uvm_vmm "${core[@]}"
module UVMVirtualization -- uvm/Sources/UVMVirtualization
module uvm -- uvm/Sources/uvm
"${cc[@]}" -c c/plist.s -o c/plist.o
program uvm uvm UVMVirtualization.o ArgumentParser.o ArgumentParserToolInfo.o "${core[@]}" c/plist.o
module checks -- "$here/checks"
program swift-check checks "${core[@]}"
module steps -- "$here/steps"
program swift-steps steps "${core[@]}"
cp -R bin "$out/" 2> /dev/null
