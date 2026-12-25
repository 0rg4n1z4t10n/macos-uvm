#!/bin/bash
# In the VM: code signing, first ad hoc, then with a certificate made here for
# this test in a keychain of its own. Both are deleted at the end. sign.sh certificate: only the second part.
: "${HOME:=/var/root}"; export HOME DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer TMPDIR=/uvm/tmp/
w=/uvm/work/sign; rm -rf $w; mkdir -p $w; cd $w || exit 1
run() { local t=$SECONDS out rc; out=$("$@" 2>&1); rc=$?; echo "rc $rc, $((SECONDS - t)) s: $*" | cut -c1-160; echo "$out" | tail -"${N:-3}" | cut -c1-250 | sed 's/^/    /'; }
id=$(xcrun simctl list devices | grep uvm-iphone | grep -oE '[0-9A-F-]{36}' | head -1)

printf 'print("signed program runs")\n' > a.swift
if [ "${1:-}" != certificate ]; then
echo "== ad hoc"
run xcrun --sdk macosx swiftc a.swift -o mac
run codesign -f -s - --identifier dev.uvm.probe -o runtime mac
run codesign --verify --deep --strict -v mac; run ./mac
printf x >> mac; run codesign --verify --strict -v mac
(cd /uvm/app && run xcodebuild -project Probe.xcodeproj -scheme Probe -derivedDataPath /uvm/work/dds -destination "platform=iOS Simulator,id=$id" CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES CODE_SIGN_IDENTITY=- build)
s=$(find /uvm/work/dds/Build/Products -name Probe.app | head -1); run codesign --verify --deep --strict -v "$s"; N=8 run codesign -dvv "$s"
cp -R /uvm/work/dd/Build/Products/Release-iphoneos/Probe.app . && run codesign -f -s - Probe.app && run codesign --verify --deep --strict -v Probe.app
fi
[ -d Probe.app ] || cp -R "$(ls -d /uvm/work/dd/Build/Products/*/Probe.app | head -1)" .

echo "== certificate in a temporary keychain"
printf '[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=uvm signing test\n[e]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\nbasicConstraints=critical,CA:false\n' > c.cnf
run openssl req -x509 -newkey rsa:2048 -nodes -days 2 -config c.cnf -keyout k.pem -out c.pem
run openssl pkcs12 -export -inkey k.pem -in c.pem -out c.p12 -passout pass:uvm
k=$w/test.keychain-db
run security create-keychain -p uvm "$k"; run security unlock-keychain -p uvm "$k"
run security import c.p12 -k "$k" -P uvm -T /usr/bin/codesign
run security set-key-partition-list -S apple-tool:,apple: -s -k uvm "$k"
run security list-keychains -d user -s "$k"
N=5 run security find-identity -p codesigning "$k"
h=$(security find-identity -p codesigning "$k" | grep -oE '[0-9A-F]{40}' | head -1)
run xcrun --sdk macosx swiftc a.swift -o mac2; run codesign -f -s "$h" --keychain "$k" mac2; run codesign -f -s "uvm signing test" --keychain "$k" mac2; N=8 run codesign -dvv mac2; run codesign --verify --strict -v mac2
ls -ld /Library/Security /Library/Security/* /System/Library/Keychains/*.keychain* 2>&1 | head -8; mkdir -p "/Library/Security/Trust Settings"
run security add-trusted-cert -d -r trustRoot -p codeSign -k "$k" c.pem; N=5 run security find-identity -v -p codesigning "$k"
run codesign -f -s "$h" --keychain "$k" mac2; tail -200 /var/log/system.log | grep -iE "codesign|trustd|security|authd" | tail -8 | cut -c1-250
N=8 run codesign -dvv mac2; run codesign --verify --strict -v mac2; run ./mac2
run codesign -f -s "$h" --keychain "$k" --deep Probe.app; run codesign --verify --deep --strict -v Probe.app
run security delete-keychain "$k"; rm -f k.pem c.p12 c.pem c.cnf; ls $w
