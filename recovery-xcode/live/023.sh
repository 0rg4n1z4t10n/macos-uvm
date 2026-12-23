#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; d=/tmp/uvm-root
c() { echo "--- $*"; sudo perl -e 'alarm ${LIM:-100}; exec @ARGV' /usr/sbin/chroot $d /usr/bin/env -i HOME=/uvm/root TMPDIR=/uvm/work/ PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer /bin/bash -c "cd /uvm/work; $*" 2>&1 | cut -c1-500 | tail -${N:-14}; echo "rc ${PIPESTATUS[0]}"; }
X=/uvm/Xcode.app/Contents/Developer; B=$X/Toolchains/XcodeDefault.xctoolchain/usr/bin; S=$X/Platforms
grep "/Library/Apple" $GITHUB_WORKSPACE/recovery-xcode/added.txt > apple.txt; $T/addhost.sh $d apple.txt
sudo umount -f $d/uvm/xcode; sudo mkdir -p $d/uvm/Xcode.app
sudo mount_nfs -o ro,vers=3,resvport,nolocks localhost:/System/Volumes/Data$(readlink -f /Applications/Xcode.app) $d/uvm/Xcode.app
sudo ln -sfn /uvm/Xcode.app $d/Applications/Xcode.app; sudo ln -sfn /uvm/Xcode.app/Contents/Developer $d/System/Volumes/Data/private/var/db/xcode_select_link
sudo cp /Library/Preferences/com.apple.dt.Xcode.plist $d/System/Volumes/Data/Library/Preferences/
c "$X/usr/bin/actool --version"
c "xcrun --sdk iphonesimulator --show-sdk-path; xcrun --find swiftc; xcode-select -p"
c "xcodebuild -showsdks"
N=40 c "time xcodebuild -project app/Probe.xcodeproj -target Probe -configuration Debug -sdk iphonesimulator SYMROOT=/uvm/work/b2 OBJROOT=/uvm/work/o2 CODE_SIGNING_ALLOWED=NO EXCLUDED_SOURCE_FILE_NAMES='Assets.xcassets LaunchScreen.storyboard' ASSETCATALOG_COMPILER_APPICON_NAME= build"
sudo find $d/uvm/work/b2 -maxdepth 3 | head
