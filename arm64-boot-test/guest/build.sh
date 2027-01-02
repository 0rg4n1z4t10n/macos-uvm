#!/bin/bash
# Builds uvm-init, uvm-net, uvm-window, uvm-draw, uvm-where, uvm-ahead, uvm-bar.dylib, uvm-rules.dylib and, for this Mac, hostfs into the folder $1.
# uvm-init may mark a disk as protected, uvm-net is uvm-init with Apple's entitlement to name network cards, uvm-window may post events, uvm-draw may look at the screen, uvm-where may look into other programs, uvm-bar.dylib is for the program of the menu bar, uvm-rules.dylib keeps translated sandbox rules, uvm-remote is the SSH server of a remote session. The guest accepts them because
# their hashes are in the trust cache. uvm-init is arm64e like Apple's own programs: the kernel keeps one mapping of the library cache for each kind of
# processor code, and the first command would have to make a second one.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$here/../../vmm"
if [ "$(uname -s)" = Darwin ]; then
  "$here/init.sh" "$out"
else
  "$here/../linux/parts.sh" "$out" "$("$here/init.sh" --key)" uvm-init uvm-net
fi
clang -O2 -Wall -fobjc-arc -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-window" "$here/../window/guest.m" -framework AppKit -framework ApplicationServices -framework IOSurface -lcompression
codesign -s - --force --entitlements "$here/window-entitlements.plist" "$out/uvm-window"
clang -O2 -Wall -fobjc-arc -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-draw" "$here/../window/draw.m" -framework AppKit -framework IOSurface -framework Metal -framework QuartzCore
codesign -s - --force --entitlements "$here/window-entitlements.plist" "$out/uvm-draw"
clang -O2 -Wall -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-where" "$here/../window/where.c"
codesign -s - --force --entitlements "$here/where-entitlements.plist" "$out/uvm-where"
if [ -z "${NO_TICKET:-}" ]; then # the automatic tests are in every app, and not in the PKG
  clang -O2 -Wall -fobjc-arc -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-apps" "$here/bundled.m" -framework AppKit -framework ApplicationServices
  codesign -s - --force --entitlements "$here/apps-entitlements.plist" "$out/uvm-apps"
fi
(cd "$here" && clang -O2 -Wall -Wl,-x,-S -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-task" task.c)
python3 "$here/platform.py" "$out/uvm-task" arm64e
codesign -s - --force "$out/uvm-task"
clang -O2 -Wall -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-ahead" "$here/ahead.c"
codesign -s - --force "$out/uvm-ahead"
clang -O2 -Wall -fobjc-arc -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-session" "$here/session.m" -framework Foundation
codesign -s - --force --entitlements "$here/session-entitlements.plist" "$out/uvm-session"
clang -O2 -Wall -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-bind" "$here/bind.c"
codesign -s - --force --entitlements "$here/bind-entitlements.plist" "$out/uvm-bind"
clang -O2 -Wall -arch arm64 -mmacosx-version-min=11.0 -o "$out/uvm-any" "$here/../window/any.c"
codesign -s - --force --entitlements "$here/any-entitlements.plist" "$out/uvm-any"
clang -O2 -Wall -arch arm64 -mmacosx-version-min=11.0 -dynamiclib -o "$out/uvm-bar.dylib" "$here/bar.c"
python3 "$here/platform.py" "$out/uvm-bar.dylib" arm64e
codesign -s - --force "$out/uvm-bar.dylib"
clang -O2 -Wall -arch arm64 -mmacosx-version-min=11.0 -dynamiclib -install_name /usr/lib/uvm-rules.dylib -o "$out/uvm-rules.dylib" "$here/rules.c" -lsandbox
python3 "$here/platform.py" "$out/uvm-rules.dylib" arm64e /usr/lib/libsandbox.1.dylib
codesign -s - --force "$out/uvm-rules.dylib"
if [ -z "${NO_REMOTE:-}" ]; then
  clang -O2 -Wall -fobjc-arc -arch arm64 -mmacosx-version-min=15.0 -o "$out/ios-hello" "$here/ios-hello.m" -framework Foundation
  python3 "$here/platform.py" "$out/ios-hello" 2
  codesign -s - --force --entitlements "$here/ios-entitlements.plist" "$out/ios-hello"
fi
[ -n "${NO_REMOTE:-}" ] || (cd "$here/remote" && CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags "-s -w -B gobuildid" -o "$out/uvm-remote" .)
[ -n "${NO_REMOTE:-}" ] || codesign -s - --force "$out/uvm-remote"
[ -n "${NO_TICKET:-}" ] || (cd "$here/ticket" && CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags "-s -w -B gobuildid" -o "$out/uvm-ticket" .)
[ -n "${NO_TICKET:-}" ] || codesign -s - --force "$out/uvm-ticket"
clang -O2 -Wall -arch "${2:-$(uname -m)}" -mmacosx-version-min=15.0 -o "$out/hostfs" hostbase/hostfs.c hostbase/hfsclean.c
codesign -s - --force --options runtime "$out/hostfs"
