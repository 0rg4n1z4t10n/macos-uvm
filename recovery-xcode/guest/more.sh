#!/bin/bash
# In the VM, as root after setup.sh: what else of Xcode works here, each with a time limit: an archive, a Metal shader, a Swift package with
# its tests, the debugger, and whether the tools for devices, uploads and results start at all. Needs no iPhone.
: "${HOME:=/var/root}"; export HOME DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer TMPDIR=/uvm/tmp/
w=/uvm/work/more; rm -rf $w; mkdir -p $w; cd $w || exit 1
try() { # SECONDS NAME COMMAND...
  local limit=$1 name=$2 t=$SECONDS out rc; shift 2
  out=$(/usr/bin/perl -e 'alarm shift; exec @ARGV' "$limit" "$@" 2>&1 < /dev/null); rc=$?
  echo "$name: rc $rc, $((SECONDS - t)) s"; grep -vE '^[[:space:]]*$' <<< "$out" | tail -"${N:-3}" | cut -c1-240 | sed 's/^/    /'
}
try 400 "archive for iPhone, unsigned" xcodebuild -quiet -project /uvm/app/Probe.xcodeproj -scheme Probe -derivedDataPath /uvm/work/dda -destination generic/platform=iOS -archivePath $w/Probe.xcarchive CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO archive
find Probe.xcarchive -maxdepth 4 2> /dev/null | head -8
printf 'kernel void f(device float *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a[i] *= 2; }\n' > a.metal
try 60 "Metal shader compiled" xcrun -sdk iphoneos metal -c a.metal -o a.air
try 60 "Metal library linked" xcrun -sdk iphoneos metallib a.air -o a.metallib
printf 'int main(void) { int n = 41; n++; return n; }\n' > d.c; try 60 "C program with symbols" xcrun -sdk macosx clang -g d.c -o d
N=6 try 60 "debugger" xcrun lldb -b -o "breakpoint set -n main" -o run -o "bt 1" -o continue d
mkdir -p Sources/Two Tests/TwoTests
printf '// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "Two", targets: [.target(name: "Two"), .testTarget(name: "TwoTests", dependencies: ["Two"])])\n' > Package.swift
printf 'public func two() -> Int { 2 }\n' > Sources/Two/Two.swift
printf 'import XCTest\nimport Two\nfinal class T: XCTestCase { func testTwo() { XCTAssertEqual(two(), 2) } }\n' > Tests/TwoTests/T.swift
try 300 "Swift package built" swift build
try 300 "Swift package's tests" swift test
try 60 "results tool" xcrun xcresulttool version
try 60 "coverage tool" xcrun xccov --help
try 90 "Instruments' recorder lists devices" xcrun xctrace list devices
try 60 "devices over USB and network" xcrun devicectl list devices
try 60 "notarytool" xcrun notarytool --version
try 60 "altool" xcrun altool --version
try 60 "stapler" xcrun stapler help
