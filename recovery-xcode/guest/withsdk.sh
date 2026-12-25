#!/bin/bash
# withsdk [-s macosx|iphoneos|iphonesimulator] COMMAND...: run Xcode's compilers and tools on a Recovery that has none of
# macOS's /usr/bin shims, so nothing else tells them which SDK to use. -s is macosx if absent.
x=$(cd "$(dirname "$0")/../Xcode.app/Contents/Developer" && pwd) || exit 1
s=macosx; [ "${1:-}" = -s ] && { s=$2; shift 2; }
case $s in macosx) p=MacOSX ;; iphoneos) p=iPhoneOS ;; iphonesimulator) p=iPhoneSimulator ;; *) echo "withsdk: no SDK $s" >&2; exit 64 ;; esac
export DEVELOPER_DIR=$x SDKROOT=$x/Platforms/$p.platform/Developer/SDKs/$p.sdk PATH=$x/Toolchains/XcodeDefault.xctoolchain/usr/bin:$x/usr/bin:$PATH
exec "$@"
