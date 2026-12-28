#!/bin/bash
# build-mac.sh OUT: the engine for a Mac, on a Mac with Xcode, as it is. OUT gets include/, engine.a, cc and link, as with build-linux.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/source.sh"
mkdir -p "$1" && out=$(cd "$1" && pwd)
hh=$(engine_source "$out/source")
"$hh/build.sh" release --library-only
rm -rf "$out/include" && cp -R "$hh/Sources/CEngine/include" "$out/include"
cp "$out/source/LICENSE" "$out/LICENSE.engine"
cp "$hh/.build/release/libEngine.a" "$out/engine.a"
cat > "$out/cc" <<-'END'
	#!/bin/sh
	exec xcrun clang -arch arm64 -mmacosx-version-min=15.0 -march=armv8.5-a "$@"
END
cat > "$out/link" <<-END
	#!/bin/bash
	exec xcrun swiftc -target arm64-apple-macosx15.0 "\$@" "$out/engine.a" -framework AudioToolbox
END
chmod +x "$out/cc" "$out/link"
