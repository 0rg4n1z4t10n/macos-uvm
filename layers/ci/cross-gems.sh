#!/bin/bash
# cross-gems.sh RUBY GEM...: on Linux, compiles the C parts of GEMs for macOS with our cc layer and the macOS Ruby in RUBY.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd) ruby=$1; shift
t=$(mktemp -d); mkdir "$t/cc" "$t/gems"
pip download -q ziglang==0.17.1 --no-deps -d "$t/zig"
(cd "$t/cc" && unzip -q "$t"/zig/ziglang-*.whl 'ziglang/*' && mv ziglang zig && chmod 755 zig/zig && cp -R "$here/cc/bin" bin && "$here/cc/stubs.sh" lib
 rm -f bin/check-symbols.c; for n in c++ clang clang++ gcc g++ ar ranlib; do ln -sf cc "bin/$n"; done)
"$here/tools/rbconfig.sh" "$ruby"
grep -E '"(CC|CXX|CFLAGS|LDFLAGS|DLDFLAGS|LIBS|LIBRUBYARG|LIBRUBYARG_STATIC|MAINLIBS|LDSHARED|INSTALL|AR|ARCH_FLAG|LIBPATHFLAG|RPATHFLAG|LIBPATHENV)"' "$ruby"/lib/ruby/*/*/rbconfig.rb | cut -c1-400
grep -n "LIBPATHFLAG" "$ruby"/lib/ruby/*/mkmf.rb
export UVM_CC_ARCH=x86_64 UVM_STATE=$t PATH=$t/cc/bin:$PATH; cd "$t/gems"; failed=0
for g in "$@"; do
  gem fetch -q "${g%:*}" -v "${g#*:}" > /dev/null; gem unpack "${g%:*}-${g#*:}.gem" > /dev/null
  ruby -W0 "$here/ci/cross-gem.rb" "$ruby" "${g%:*}-${g#*:}" 2>&1 | tail -40 || failed=1
done
exit $failed
