#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version clang --version
cat > a.m <<'C'
#import <Foundation/Foundation.h>
int main(void) { @autoreleasepool { puts([[@[@"a", @"b", @"c"] componentsJoinedByString:@""] UTF8String]); } }
C
check objective-c clang -fobjc-arc -o a a.m -framework Foundation
same run-objective-c abc ./a
printf '#include <iostream>\n#include <vector>\nint main() { std::vector<int> v(6, 7); int n = 0; for (int i : v) n += i; std::cout << n << "\\n"; }\n' > b.cpp
check c++ clang++ -std=c++20 -O2 -o b b.cpp
same run-c++ 42 ./b
printf 'import Foundation\nprint([3, 1, 2].sorted().map(String.init).joined(), URL(string: "https://example.com/a")!.path)\n' > c.swift
LIMIT=300 check swift swiftc -O -o c c.swift
same run-swift "123 /a" ./c
printf 'all:\n\t@echo made\n' > Makefile
same make made make
same xcrun "$PWD/a" bash -c 'xcrun clang -fobjc-arc -framework Foundation -o a a.m && echo $PWD/a'
check sign codesign -f -s - a
finish
