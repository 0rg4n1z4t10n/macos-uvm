# iOS's first start on this Mac, the work disk, and a first read of the SDK's small files.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
SIZE=10g "$T/iphone.sh"; "$T/two.sh"
x=$(readlink -f /Applications/Xcode.app)/Contents/Developer
time find "$x"/{Toolchains/XcodeDefault.xctoolchain/usr/{lib/swift,lib/clang,include},Platforms/iPhoneSimulator.platform,Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/usr} -type f -size -4096 -print0 | xargs -0 -n 200 -P 32 cat > /dev/null
