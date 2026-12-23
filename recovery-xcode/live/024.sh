#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; d=/tmp/uvm-root
c() { echo "--- $*"; sudo perl -e 'alarm ${LIM:-100}; exec @ARGV' /usr/sbin/chroot $d /usr/bin/env -i HOME=/uvm/root TMPDIR=/uvm/work/ PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer /bin/bash -c "cd /uvm/work; $*" 2>&1 | cut -c1-500 | tail -${N:-14}; echo "rc ${PIPESTATUS[0]}"; }
X=/uvm/Xcode.app/Contents/Developer; B=$X/Toolchains/XcodeDefault.xctoolchain/usr/bin; S=$X/Platforms
while pgrep -f cmd-23.sh > /dev/null; do sleep 2; done
N=40 c "time xcodebuild -project app/Probe.xcodeproj -target Probe -configuration Release -sdk iphoneos SYMROOT=/uvm/work/b3 OBJROOT=/uvm/work/o3 CODE_SIGNING_ALLOWED=NO EXCLUDED_SOURCE_FILE_NAMES='Assets.xcassets LaunchScreen.storyboard' ASSETCATALOG_COMPILER_APPICON_NAME= build"
N=60 c "time xcodebuild -project app/Probe.xcodeproj -target Probe -configuration Debug -sdk iphonesimulator SYMROOT=/uvm/work/b4 OBJROOT=/uvm/work/o4 CODE_SIGNING_ALLOWED=NO build"
sudo find $d/uvm/work/b3 $d/uvm/work/b4 -maxdepth 3 | head -40
