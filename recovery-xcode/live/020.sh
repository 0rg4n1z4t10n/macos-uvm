#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; d=/tmp/uvm-root
c() { echo "--- $*"; sudo perl -e 'alarm ${LIM:-100}; exec @ARGV' /usr/sbin/chroot $d /usr/bin/env -i HOME=/uvm/root TMPDIR=/uvm/work/ PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/uvm/xcode/Contents/Developer /bin/bash -c "cd /uvm/work; $*" 2>&1 | cut -c1-500 | tail -${N:-14}; echo "rc ${PIPESTATUS[0]}"; }
X=/uvm/xcode/Contents/Developer; B=$X/Toolchains/XcodeDefault.xctoolchain/usr/bin; S=$X/Platforms
export LIM=420 N=25
time c "$X/usr/bin/xcodebuild -project app/Probe.xcodeproj -target Probe -configuration Debug -sdk iphonesimulator SYMROOT=/uvm/work/b OBJROOT=/uvm/work/o CODE_SIGNING_ALLOWED=NO EXCLUDED_SOURCE_FILE_NAMES='Assets.xcassets LaunchScreen.storyboard' ASSETCATALOG_COMPILER_APPICON_NAME= build"
sudo find $d/uvm/work/b -maxdepth 3 | head -20
