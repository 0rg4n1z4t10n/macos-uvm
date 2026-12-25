#!/bin/bash
# build.sh OUT [LICENCES]: gvproxy (containers/gvisor-tap-vsock, Apache-2.0) at the pinned version, from its source as Go's module
# proxy and checksum database give it, with uvm_filter.go added and forwarders.patch applied: a VM reaches the internet
# but not the Mac, its networks or unrouted addresses (README.md). GOOS and GOARCH as for go build. LICENCES gets the
# licence texts of gvproxy and of every module built into it; with OUT "-" only those are written.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$1 licences=${2:-}
version=v0.9.1
work=$(mktemp -d); trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT
# gvisor-tap-vsock asks for a newer Go than uvm-runner: let go fetch that toolchain (checked against Go's checksum database).
export GOFLAGS=-modcacherw GOPATH=$work/gopath GOTOOLCHAIN=auto
src=$(go mod download -json "github.com/containers/gvisor-tap-vsock@$version" | sed -n 's/^\t"Dir": "\(.*\)",$/\1/p')
[ -d "$src" ] || { echo "gvproxy: cannot download $version" >&2; exit 1; }
cp -R "$src" "$work/src"; chmod -R u+w "$work/src"
cp "$here/uvm_filter.go" "$here/uvm_filter_test.go" "$work/src/pkg/services/forwarder/"
patch -s -d "$work/src" -p1 < "$here/forwarders.patch"
cd "$work/src"
if [ -n "$licences" ]; then
  { echo "gvproxy $version (github.com/containers/gvisor-tap-vsock), with macos-uvm's changes (vmm/net), and the modules built into it."
    go list -deps -f '{{with .Module}}{{.Path}}@{{.Version}} {{.Dir}}{{end}}' ./cmd/gvproxy | sort -u | while read -r mod dir; do
      echo; echo "== ${mod%@}"
      found=0
      for f in "$dir"/LICENSE* "$dir"/LICENCE* "$dir"/COPYING* "$dir"/NOTICE* "$dir"/PATENTS; do
        [ -f "$f" ] || continue; found=1; echo "-- $(basename "$f")"; cat "$f"
      done
      [ $found = 1 ] || { echo "gvproxy: no licence text in $mod" >&2; exit 1; }
    done; } > "$licences"
fi
[ "$out" = - ] && exit 0
[ "$(go env GOOS)/$(go env GOARCH)" != "$(go env GOHOSTOS)/$(go env GOHOSTARCH)" ] || go test ./pkg/services/forwarder/ -run TestRefused > /dev/null
CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o "$out" ./cmd/gvproxy
echo "gvproxy $version with uvm's filter: $out"
