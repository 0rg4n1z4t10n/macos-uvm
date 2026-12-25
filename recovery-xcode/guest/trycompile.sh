#!/bin/bash
# In the VM: compile a Swift and a C program for the Mac and a Swift file for iPhone, with Xcode on plain Recovery.
set -e
PATH=/Volumes/uvmxcode/bin:$PATH
for _ in $(seq 40); do [ -d /Volumes/uvmwork ] && break; sleep 0.25; done
export TMPDIR=/Volumes/uvmwork/tmp/ HOME=/var/root; mkdir -p $TMPDIR; cd $TMPDIR
printf 'print("hello from Swift")\n' > a.swift
printf '#include <stdio.h>\nint main() { puts("hello from C"); }\n' > a.c
printf 'import UIKit\nlet v = UIView()\n' > u.swift
withsdk swiftc a.swift -o a; ./a | grep "hello from Swift"
withsdk clang a.c -o c; ./c | grep "hello from C"
withsdk -s iphoneos swiftc -target arm64-apple-ios18.0 -c u.swift; file u.o 2> /dev/null || ls -l u.o
