#!/bin/bash
# Builds dist/macos-uvm-<version>.pkg on macOS: uvm, uvm-agent and (if runner/ exists) uvm-runner.
# Cross-builds arm64 on Intel Macs too. Binaries are ad-hoc signed; uvm needs the com.apple.security.virtualization entitlement.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(tr -d ' \n' < VERSION)
echo "let uvmVersion = \"$VERSION\"" > Sources/uvm/Version.swift

swift build -c release --arch arm64 --product uvm
swift build -c release --arch arm64 --product uvm-agent
BIN=$(swift build -c release --arch arm64 --show-bin-path)

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$ROOT/usr/local/bin" "$ROOT/usr/local/libexec/macos-uvm"
cp "$BIN/uvm" "$ROOT/usr/local/bin/uvm"
cp "$BIN/uvm-agent" "$ROOT/usr/local/libexec/macos-uvm/uvm-agent"
codesign --force --sign - --entitlements Resources/uvm.entitlements "$ROOT/usr/local/bin/uvm"
codesign --force --sign - "$ROOT/usr/local/libexec/macos-uvm/uvm-agent"

# Example manifests, the runner's guest script (examples/runner refers to it
# as ../../runner/guest/install-runner.sh) and the benchmark, for `uvm build
# --example NAME` and `uvm bench`.
SHARE="$ROOT/usr/local/share/macos-uvm"
mkdir -p "$SHARE/runner/guest"
cp -R examples "$SHARE/examples"
cp scripts/bench.sh "$SHARE/bench.sh"
[ -f runner/guest/install-runner.sh ] && cp runner/guest/install-runner.sh "$SHARE/runner/guest/"
chmod -R a+rX "$SHARE"

if [ -f runner/go.mod ]; then
  (cd runner && GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -X main.version=$VERSION" -o "$ROOT/usr/local/bin/uvm-runner" ./cmd/uvm-runner)
  codesign --force --sign - "$ROOT/usr/local/bin/uvm-runner"
fi

ENTITLEMENTS=$(codesign --display --entitlements - "$ROOT/usr/local/bin/uvm" 2>&1)
case "$ENTITLEMENTS" in *com.apple.security.virtualization*) ;; *) echo "uvm is missing the virtualization entitlement" >&2; exit 1 ;; esac
if [ "$(uname -m)" = arm64 ]; then "$ROOT/usr/local/bin/uvm" --version; fi
file "$ROOT/usr/local/bin/uvm" | grep -q arm64

mkdir -p dist
pkgbuild --root "$ROOT" --identifier dev.uvm.macos-uvm --version "$VERSION" --install-location / dist/component.pkg
productbuild --package dist/component.pkg "dist/macos-uvm-$VERSION.pkg"
rm dist/component.pkg
for f in usr/local/bin/uvm usr/local/libexec/macos-uvm/uvm-agent usr/local/share/macos-uvm/bench.sh \
         usr/local/share/macos-uvm/examples/minimal/uvm.yaml usr/local/share/macos-uvm/runner/guest/install-runner.sh; do
  pkgutil --payload-files "dist/macos-uvm-$VERSION.pkg" | grep -q "$f" || { echo "PKG is missing $f" >&2; exit 1; }
done
echo "dist/macos-uvm-$VERSION.pkg"
