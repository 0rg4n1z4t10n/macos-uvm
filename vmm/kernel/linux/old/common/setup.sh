#!/bin/bash
# ../../setup.sh for an older release. Its DriverKit files are made from its own .iig files, by PureDarwin's iig-tools.
# Usage: CCTOOLS=PREFIX setup.sh DIR TOOLS SDK    TOOLS: where iig-tools goes; SDK: the macOS version to build for, such as 14.5
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) lx=$1 tools=$(realpath -m "$2") sdk=$3 commit=28010c688caab7eb5400b9c98faa5b1e538e0108
[ ! -x "$lx/env.sh" ] || exit 0
rm -rf "$tools"
git init -q "$tools"
git -C "$tools" fetch -q --depth 1 https://github.com/PureDarwin/iig-tools.git $commit
git -C "$tools" -c advice.detachedHead=false checkout -q $commit
c++ -std=c++17 -O2 -I"$tools/include" "$tools"/src/*.cpp -o "$tools/iig"
none=$(mktemp -d)
trap 'rm -rf "$none"' EXIT
mkdir -p "$none/src/Kernel/xnu/iokit/DriverKit"
touch "$none/src/Kernel/xnu/iokit/DriverKit"/none.{h,iig.cpp}
"$here/../../setup.sh" "$lx" "$none"
sed -i "s/echo 15\.5; exit/echo $sdk; exit/" "$lx/usrbin/xcrun"
sed -i "s/macos15\.5/macos$sdk/" "$lx/tools"/{clang.real,cc}
sed "s#@TOOLS@#$tools#; s#@SDK@#$sdk#" "$here/iig.sh" >"$lx/tools/iig"
chmod +x "$lx/tools/iig"
# The check of the debugger's macros is a script next to a module named like one of Python's own.
sed -i 's/ HOST_CC=/ PYTHONSAFEPATH=1&/' "$lx/env.sh"
ln -sf "$(type -P python3)" "$lx/usrbin/python"
# AvailabilityVersions of macOS 13 makes a header for dyld with a Ruby script. Nothing here reads it.
printf '#!/bin/sh\nexit 0\n' >"$lx/usrbin/ruby"
chmod +x "$lx/usrbin/ruby"
