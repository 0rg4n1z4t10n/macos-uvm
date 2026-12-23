#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; d=/tmp/uvm-root
for i in $(hdiutil info | awk "/image-path.*root-plain/ {f=1} f \$T/chroot.sh\$T/chroot.sh /^\/dev\/disk[0-9]+[^s]/ {print \$1; f=0}"); do hdiutil detach -force $i; done; $T/chroot.sh "$OUT/root-plain.raw" 2>&1 | tail -20
sudo cp -R "$GITHUB_WORKSPACE/recovery-xcode/app" $d/uvm/work/app
printf 'import Foundation\nprint("hello from", ProcessInfo.processInfo.operatingSystemVersionString)\n' | sudo tee $d/uvm/work/h.swift > /dev/null
printf '#include <stdio.h>\nint main(void){puts("hello from C");}\n' | sudo tee $d/uvm/work/h.c > /dev/null
c() { echo "--- $*"; sudo perl -e 'alarm 100; exec @ARGV' /usr/sbin/chroot $d /usr/bin/env -i HOME=/uvm/root TMPDIR=/uvm/work/ PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/uvm/xcode/Contents/Developer /bin/bash -c "cd /uvm/work; $*" 2>&1 | cut -c1-500 | tail -14; echo "rc ${PIPESTATUS[0]}"; }
X=/uvm/xcode/Contents/Developer; B=$X/Toolchains/XcodeDefault.xctoolchain/usr/bin; S=$X/Platforms
c sw_vers
c $B/clang --version
c "$B/clang -isysroot $S/MacOSX.platform/Developer/SDKs/MacOSX.sdk h.c -o h && ./h"
c $B/swiftc -version
c "$B/swiftc -sdk $S/MacOSX.platform/Developer/SDKs/MacOSX.sdk h.swift -o hs && ./hs"
c "$B/swiftc -sdk $S/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk -target x86_64-apple-ios17.0-simulator h.swift -o hi && file hi || ls -la hi"
c $X/usr/bin/xcodebuild -version
c "$X/usr/bin/simctl list runtimes"
c "$X/usr/bin/actool --version"
