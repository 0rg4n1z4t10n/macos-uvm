#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
tar -xf files/go*.tar.gz
rm -rf files go/test go/api go/doc
cat > env.sh <<'ENV'
export GOPATH=${UVM_STATE:-/Volumes/uvmwork}/go GOCACHE=${UVM_STATE:-/Volumes/uvmwork}/go-build GOTOOLCHAIN=local GOTELEMETRY=off
export PATH=$GOPATH/bin:$PATH
ENV
