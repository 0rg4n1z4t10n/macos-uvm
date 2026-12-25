#!/bin/bash
# gvproxy.sh OUT: the network switch for our VM (containers/gvisor-tap-vsock, Apache-2.0), as its makers built it, without the part for Intel.
set -euo pipefail
v=v0.9.1 sum=25d14c07b1aa04a99ceca014be7fb723be045a8884320b59e5b14dbe58e1eff3
curl -fsSL --retry 3 -o "$1/gvproxy" "https://github.com/containers/gvisor-tap-vsock/releases/download/$v/gvproxy-darwin"
echo "$sum  $1/gvproxy" | shasum -a 256 -c - > /dev/null
lipo -thin arm64 "$1/gvproxy" -output "$1/gvproxy.arm64" && mv "$1/gvproxy.arm64" "$1/gvproxy"
chmod 755 "$1/gvproxy"
