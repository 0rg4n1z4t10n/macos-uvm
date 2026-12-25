#!/bin/bash
# build.sh OUT: gvproxy (containers/gvisor-tap-vsock, Apache-2.0) at the pinned version, from its source as Go's module
# proxy and checksum database give it, with uvm_filter.go added and forwarders.patch applied: a VM reaches the internet
# but not the Mac, its networks or unrouted addresses (README.md). GOOS and GOARCH as for go build.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$1
version=v0.9.1
work=$(mktemp -d); trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT
export GOFLAGS=-modcacherw GOPATH=$work/gopath
src=$(go mod download -json "github.com/containers/gvisor-tap-vsock@$version" | sed -n 's/^\t"Dir": "\(.*\)",$/\1/p')
[ -d "$src" ] || { echo "gvproxy: cannot download $version" >&2; exit 1; }
cp -R "$src" "$work/src"; chmod -R u+w "$work/src"
cp "$here/uvm_filter.go" "$here/uvm_filter_test.go" "$work/src/pkg/services/forwarder/"
patch -s -d "$work/src" -p1 < "$here/forwarders.patch"
(cd "$work/src" && go test ./pkg/services/forwarder/ -run TestRefused > /dev/null && \
  CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o "$out" ./cmd/gvproxy)
echo "gvproxy $version with uvm's filter: $out"
