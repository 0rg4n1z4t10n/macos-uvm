#!/bin/bash
# build.sh OUT: on a Mac with Xcode, the folder that run.sh needs. The engine is Hybrid Hypervisor (MIT), as it is, at one commit.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=${1:?folder}
engine=https://github.com/nfzerox/virtualintelmaconapplesilicon
commit=08136f6fe7d3d8c0398f8b13db7c0b5f13bfa4e9
mkdir -p "$out" && out=$(cd "$out" && pwd)
work=$(mktemp -d)
git init -q "$work" && git -C "$work" fetch -q --depth 1 "$engine" $commit && git -C "$work" checkout -q FETCH_HEAD
hh=$work/Source/HybridHypervisor x86=$work/Source/HybridHypervisor/Tests/x86

"$hh/build.sh" release --library-only
(cd "$hh" && xcrun swift build --build-system native --triple arm64-apple-macosx11.0 -Xswiftc -target -Xswiftc arm64-apple-macosx11.0 -Xcc -mmacosx-version-min=11.0 -c release --product engine-run)
cp "$hh/.build/release/engine-run" "$out/engine"
cp "$work/LICENSE" "$out/LICENSE.engine"

o=$work/o; mkdir "$o"
plain=(-target x86_64-apple-macos10.9 -march=x86-64 -O2 -ffreestanding -fno-builtin -fno-stack-protector -fno-unwind-tables -fno-asynchronous-unwind-tables -mno-red-zone)
kernel=(-static -w -mno-implicit-float -fno-vectorize -fno-slp-vectorize)
high=(-segaddr __TEXT 0xFFFF800000100000 -segaddr __DATA 0xFFFF800000800000)
image() { xcrun ld -arch x86_64 -preload -no_uuid -pagezero_size 0 -o "$out/$1" "${@:2}"; }
for s in kstubs kentry smpstubs; do xcrun clang -target x86_64-apple-macos10.9 -c "$x86/kernel/$s.s" -o "$o/$s.o"; done
xcrun clang "${plain[@]}" -static -w -c "$x86/kernel/kernel.c" -o "$o/kernel.o"
xcrun clang "${plain[@]}" "${kernel[@]}" -mcx16 -c "$x86/kernel/smp.c" -o "$o/smp.o"
image test-kernel -e _kstart "${high[@]}" "$o/kentry.o" "$o/kernel.o" "$o/kstubs.o"
image test-kernel-smp -e _kstart "${high[@]}" "$o/smpstubs.o" "$o/smp.o"
xcrun clang "${plain[@]}" -I"$x86" -Wno-incompatible-library-redeclaration -Wno-format -c "$x86/flatlibc.c" -o "$o/flatlibc.o"
xcrun clang "${plain[@]}" -I"$x86" -Wno-incompatible-library-redeclaration -DFLAT -c "$here/jobs.c" -o "$o/jobs.o"
image jobs.image -e _flat_start -segaddr __TEXT 0x100000000000 -segaddr __DATA 0x100010000000 "$o/jobs.o" "$o/flatlibc.o"

for a in arm64 x86_64; do
  for p in jobs stops; do xcrun clang -arch $a -mmacosx-version-min=15.0 -O2 -Wall -Wextra "$here/$p.c" -o "$out/$p.$a"; done
done
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -Wall -Wextra "$here/bits.c" "$here/guest.S" -framework Hypervisor -o "$out/bits"
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -Wall -Wextra -fobjc-arc "$here/names.m" -framework Foundation -framework Virtualization -o "$out/names"
strip "$out/engine"
for p in engine bits; do codesign -s - --force --entitlements "$here/hypervisor.plist" "$out/$p"; done
cp "$here/run.sh" "$here/README.md" "$out"
ls -l "$out"
