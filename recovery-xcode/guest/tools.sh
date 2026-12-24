#!/bin/bash
# In the VM: do Xcode's command line tools start, and can they compile?
export HOME=/var/root DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer TMPDIR=/uvm/tmp/
cd /uvm/work || exit 1
run() { local t=$SECONDS out rc; out=$("$@" 2>&1); rc=$?; echo "rc $rc, $((SECONDS - t)) s: $*" | cut -c1-150; echo "$out" | tail -"${N:-4}" | cut -c1-300 | sed 's/^/    /'; }
printf '#include <stdio.h>\nint main() { puts("hello from C"); }\n' > a.c
printf 'print("hello from Swift")\n' > a.swift
printf 'import UIKit\nlet v = UIView()\n' > u.swift
run xcrun --version
run xcrun --sdk iphonesimulator --show-sdk-path
run xcrun --sdk macosx clang a.c -o a.out; run ./a.out
run xcrun --sdk macosx swiftc a.swift -o s.out; run ./s.out
run xcrun --sdk iphonesimulator swiftc -target x86_64-apple-ios18.0-simulator -c u.swift
run xcrun --sdk iphoneos swiftc -target arm64-apple-ios18.0 -c u.swift
run xcodebuild -version
N=30 run xcodebuild -showsdks
