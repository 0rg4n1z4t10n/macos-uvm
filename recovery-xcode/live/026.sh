#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; d=/tmp/uvm-root
c() { echo "--- $*"; sudo perl -e 'alarm ${LIM:-100}; exec @ARGV' /usr/sbin/chroot $d /usr/bin/env -i HOME=/uvm/root TMPDIR=/uvm/work/ PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer /bin/bash -c "cd /uvm/work; $*" 2>&1 | cut -c1-500 | tail -${N:-14}; echo "rc ${PIPESTATUS[0]}"; }
X=/uvm/Xcode.app/Contents/Developer; B=$X/Toolchains/XcodeDefault.xctoolchain/usr/bin; S=$X/Platforms
F="CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS=-disable-sandbox"
N=8 c "time xcodebuild -quiet -project app/Probe.xcodeproj -target Probe -configuration Release -sdk iphoneos SYMROOT=/uvm/work/b5 OBJROOT=/uvm/work/o5 $F EXCLUDED_SOURCE_FILE_NAMES='Assets.xcassets LaunchScreen.storyboard' ASSETCATALOG_COMPILER_APPICON_NAME= build"
N=8 c "time xcodebuild -quiet -project app/Probe.xcodeproj -target Probe -target ProbeTests -target ProbeUITests -configuration Debug -sdk iphonesimulator ARCHS=x86_64 SYMROOT=/uvm/work/b6 OBJROOT=/uvm/work/o6 $F EXCLUDED_SOURCE_FILE_NAMES='Assets.xcassets LaunchScreen.storyboard' ASSETCATALOG_COMPILER_APPICON_NAME= build"
N=50 c "time xcodebuild -quiet -project app/Probe.xcodeproj -target Probe -configuration Debug -sdk iphonesimulator ARCHS=x86_64 SYMROOT=/uvm/work/b7 OBJROOT=/uvm/work/o7 $F build"
sudo find $d/uvm/work/b5 $d/uvm/work/b6 $d/uvm/work/b7 -maxdepth 3 -type f | head -40
