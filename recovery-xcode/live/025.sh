#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; d=/tmp/uvm-root
c() { echo "--- $*"; sudo perl -e 'alarm ${LIM:-100}; exec @ARGV' /usr/sbin/chroot $d /usr/bin/env -i HOME=/uvm/root TMPDIR=/uvm/work/ PATH=/usr/bin:/bin:/usr/sbin:/sbin DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer /bin/bash -c "cd /uvm/work; $*" 2>&1 | cut -c1-500 | tail -${N:-14}; echo "rc ${PIPESTATUS[0]}"; }
X=/uvm/Xcode.app/Contents/Developer; B=$X/Toolchains/XcodeDefault.xctoolchain/usr/bin; S=$X/Platforms
V="xcrun --sdk iphonesimulator swiftc -typecheck -target x86_64-apple-ios17.0-simulator app/Probe/Counter.swift"
N=12 c "$V"
N=12 c "$V -disable-sandbox"
c "sandbox-exec -p '(version 1)(allow default)' /bin/echo sandbox ok"
c "$S/iPhoneOS.platform/Developer/usr/bin/swift-plugin-server < /dev/null; echo ended"
