# shellcheck shell=bash disable=SC2154
# Sourced by build.sh on Linux: this folder's clang, codesign, hdiutil and lipo in place of a Mac's, with zig (python3 -m pip install ziglang==0.15.2) and a hostfs for this machine.
linux=$PWD/linux
export PATH=$linux/bin:$PATH STUBS=$PWD/$out/stubs HOSTFS=$PWD/$out/hostfs-linux
export ZIG=${ZIG:-$(python3 -c 'import os, ziglang; print(os.path.join(os.path.dirname(ziglang.__file__), "zig"))')}
"$linux/stubs.py" "$linux/symbols.txt" "$STUBS"
cc -O2 -o "$HOSTFS" ../vmm/hostbase/hostfs.c ../vmm/hostbase/hfsclean.c -lpthread
