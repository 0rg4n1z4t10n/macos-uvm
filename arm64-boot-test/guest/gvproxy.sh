#!/bin/bash
# gvproxy.sh OUT LICENCES: the network switch for our VM (containers/gvisor-tap-vsock, Apache-2.0), built from its source with uvm's filter (vmm/net/gvproxy):
# the VM reaches the internet, but not this Mac and not the networks it's in. UVM_NET_LOCAL=1 lifts that.
set -euo pipefail
to=$(cd "$1" && pwd) texts=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
GOOS=darwin GOARCH=arm64 "$(dirname "$0")/../../vmm/net/gvproxy/build.sh" "$to/gvproxy" "$texts"
chmod 755 "$1/gvproxy"
