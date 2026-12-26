#!/bin/bash
# build.sh OUT: uvm-remote, for GOOS and GOARCH. Go asks for the size of a memory page in a way that the sandbox of an experiment session refuses, and ends. On this processor it's always 16 KB.
set -euo pipefail
cd "$(dirname "$0")"; out=$1 t=$(mktemp -d) from=$(go env GOROOT)/src/runtime/os_darwin.go
perl -pe 's/^(func getPageSize\(\) uintptr \{)$/$1\n\tif true { return 16384 }/' "$from" > "$t/os_darwin.go"
grep -A1 '^func getPageSize() uintptr {$' "$t/os_darwin.go" | grep -q 'return 16384' || { echo "Go's runtime changed: $from" >&2; exit 1; }
printf '{"Replace": {"%s": "%s"}}\n' "$from" "$t/os_darwin.go" > "$t/overlay.json"
CGO_ENABLED=0 go build -overlay "$t/overlay.json" -trimpath -ldflags "-s -w -B gobuildid" -o "$out" .
rm -rf "$t"
