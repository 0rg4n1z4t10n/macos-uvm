#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
tar -xf files/go*.tar.gz
rm -rf files go/test go/api go/doc
cat > env.sh <<'ENV'
export GOPATH=${UVM_STATE:-/Volumes/uvmwork}/go GOCACHE=${UVM_STATE:-/Volumes/uvmwork}/go-build GOTOOLCHAIN=local GOTELEMETRY=off
# With these Go 1.27 checks servers itself instead of asking Apple's certificate service, which the base doesn't run.
export SSL_CERT_FILE=${SSL_CERT_FILE:-/etc/ssl/cert.pem}
export GODEBUG=x509sslcertoverrideplatform=1${GODEBUG:+,$GODEBUG}
export PATH=$GOPATH/bin:$PATH
ENV
