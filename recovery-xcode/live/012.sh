#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools
X=/Applications/Xcode.app/Contents; D=$X/Developer; TC=$D/Toolchains/XcodeDefault.xctoolchain/usr/bin; CS=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A
export EXTRA_RPATHS=$X/SharedFrameworks:$X/Frameworks:$X/PlugIns
python3 $T/missing.py /tmp/rec /tmp/rec/System/Library/dyld/dyld_shared_cache_x86_64.map miss \
  xcrun=/usr/bin/xcrun clang=$TC/clang:$TC/ld:$TC/libtool swift=$TC/swift-frontend:$TC/swift-driver xcodebuild=$D/usr/bin/xcodebuild actool=$D/usr/bin/actool:$D/usr/bin/ibtoold \
  buildservice=$X/SharedFrameworks/SwiftBuild.framework simctl=$D/usr/bin/simctl:$CS/CoreSimulator simservice=$CS/XPCServices:$CS/Resources/bin idecore=$X/PlugIns/IDEiOSSupportCore.ideplugin
for g in clang swift xcodebuild simctl simservice actool; do echo "== $g needs"; grep needed miss-$g.txt | sed 's#/System/Library/##; s#/Versions/[^/]*/[^\t]*##' | cut -f1,3 | tr '\t' '<' | tr '\n' ' '; echo; done
