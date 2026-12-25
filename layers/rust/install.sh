#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
for f in files/*.tar.xz; do tar -xf "$f" --strip-components 2; done
rm -rf files manifest.in share/doc etc
cat > env.sh <<'ENV'
export CARGO_HOME=${UVM_STATE:-/Volumes/uvmwork}/cargo
export PATH=$CARGO_HOME/bin:$PATH
ENV
