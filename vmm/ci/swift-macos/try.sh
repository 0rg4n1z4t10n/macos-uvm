#!/bin/bash
# Can Ubuntu's Swift compile for macOS with the standard library of Swift's own open source toolchain, without Apple's SDK?
set -uo pipefail
cd "$(dirname "$0")"
out=$1 work=$(mktemp -d)
swift --version 2>&1
version=$(swift --version 2>&1 | grep -oE 'Swift version [0-9.]+' | grep -oE '[0-9.]+$')
curl -sSfL -o "$work/osx.pkg" "https://download.swift.org/swift-$version-release/xcode/swift-$version-RELEASE/swift-$version-RELEASE-osx.pkg" || exit 1
ls -l "$work/osx.pkg"
(cd "$work" && 7z x -y -oxar osx.pkg > /dev/null; ls -l xar; payload=$(find xar -name 'Payload*' | head -1); file "$payload"
 mkdir -p root; (gzip -dc "$payload" 2>/dev/null || 7z x -so "$payload") | (cd root && cpio -idm --quiet './usr/lib/swift/*' './usr/lib/swift_static/*' './usr/lib/clang/*' 2>&1 | tail -3))
lib=$(find "$work/root" -type d -path '*usr/lib/swift' | head -1)
echo "library: ${lib#$work}"; du -sh "$lib"
(cd "$lib" && ls; echo; ls macosx; echo; ls macosx/Swift.swiftmodule macosx/_Concurrency.swiftmodule; grep -h '^import' macosx/*.swiftmodule/x86_64*.swiftinterface | sort | uniq -c) > "$out/library.txt" 2>&1
find "$lib/.." -maxdepth 3 -name '*.txt' -o -maxdepth 3 -iname '*license*' | head
mkdir -p "$work/sdk/usr/lib"
for arch in x86_64 arm64; do
  echo "== $arch"
  swiftc -target "$arch-apple-macosx14.0" -sdk "$work/sdk" -resource-dir "$lib" -parse-as-library -O -c hello.swift -o "$work/hello-$arch.o" 2>&1 | head -40
  [ -f "$work/hello-$arch.o" ] || continue
  python3 -m ziglang cc -target "${arch/arm64/aarch64}-macos.14.0" -o "$work/hello-$arch" "$work/hello-$arch.o" -L"$lib/macosx" -lswiftCore -lswift_Concurrency -lswift_StringProcessing 2>&1 | head -30
  file "$work/hello-$arch"; strings "$work/hello-$arch" | grep '\.dylib$' 
done
