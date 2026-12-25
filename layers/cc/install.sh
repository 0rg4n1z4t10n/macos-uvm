#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
unzip -q files/ziglang-*.whl 'ziglang/*'
mv ziglang zig; chmod 755 zig/zig
rm -rf files zig/__pycache__ zig/*.py zig/doc zig/lib/docs
# Headers and sources for other systems than macOS.
for d in zig/lib/libc/include/*; do case ${d##*/} in *darwin*|*macos*|any-darwin-any|any-macos-any|any-macos.*) ;; *) rm -rf "$d" ;; esac; done
rm -rf zig/lib/libc/{glibc,musl,mingw,wasi,freebsd,netbsd,openbsd} zig/lib/libtsan
./stubs.sh lib; rm stubs.sh; mv bin/check-symbols.c .
for n in c++ clang clang++ gcc g++ ar ranlib; do ln -sf cc "bin/$n"; done
chmod 755 bin/*
if [ "$(uname)" = Darwin ]; then
  mkdir -p libexec && ZIG_GLOBAL_CACHE_DIR=/tmp/zig-first ZIG_LOCAL_CACHE_DIR=/tmp/zig-local bin/cc -Os -o libexec/check-symbols check-symbols.c
fi
rm check-symbols.c
# The C++ library is compiled at first use, which takes a minute; do it now and keep the result.
if [ "$(uname)" = Darwin ] && [ "${CC_SEED:-1}" = 1 ]; then
  mkdir seed
  printf '#include <iostream>\nint main() { std::cout << 1; }\n' > seed.cpp
  ZIG_GLOBAL_CACHE_DIR=$PWD/seed ZIG_LOCAL_CACHE_DIR=/tmp/zig-local bin/c++ -O2 -o /tmp/seed-cpp seed.cpp
  printf 'int main(void) { return 0; }\n' > seed.c
  ZIG_GLOBAL_CACHE_DIR=$PWD/seed ZIG_LOCAL_CACHE_DIR=/tmp/zig-local bin/cc -O2 -o /tmp/seed-c seed.c
  rm -f seed.c seed.cpp
fi
