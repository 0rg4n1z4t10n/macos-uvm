#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; d=/tmp/uvm-root
c() { echo "--- $*"; sudo perl -e 'alarm ${LIM:-100}; exec @ARGV' /usr/sbin/chroot $d /usr/bin/env -i HOME=/uvm/root TMPDIR=/uvm/work/ PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/uvm/xcode/Contents/Developer /bin/bash -c "cd /uvm/work; $*" 2>&1 | cut -c1-500 | tail -${N:-14}; echo "rc ${PIPESTATUS[0]}"; }
X=/uvm/xcode/Contents/Developer; B=$X/Toolchains/XcodeDefault.xctoolchain/usr/bin; S=$X/Platforms
while pgrep -f cmd-20.sh > /dev/null; do sleep 2; done
h=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; t0=$SECONDS
sudo mkdir -p $d/System/Library/dyld.recovery; sudo mv $d/System/Library/dyld/* $d/System/Library/dyld.recovery/
for f in $h/dyld_shared_cache_x86_64h*; do case $f in *.map|*.atlas) ;; *) sudo ditto $f $d/System/Library/dyld/$(basename $f) ;; esac; done
echo "copied in $((SECONDS-t0)) s"; sudo du -sh $d/System/Library/dyld; sudo cmp /usr/lib/dyld $d/usr/lib/dyld && echo "same dyld"
for m in $d/uvm/xcode $d/uvm/Library/Developer $d/dev; do sudo umount -f $m; done; sudo umount -f $d
hdiutil info | awk '/image-path/ {i=$0} /^\/dev\/disk[0-9]+\t/ && i ~ /root-plain/ {print $1}' | xargs -n1 hdiutil detach -force
$T/chroot.sh "$OUT/root-plain.raw" 2>&1 | tail -4
c sw_vers
c "$X/usr/bin/simctl list runtimes"
c "$X/usr/bin/actool --version"
export LIM=420 N=30
time c "$X/usr/bin/xcodebuild -project app/Probe.xcodeproj -target Probe -configuration Debug -sdk iphonesimulator SYMROOT=/uvm/work/b2 OBJROOT=/uvm/work/o2 CODE_SIGNING_ALLOWED=NO build"
