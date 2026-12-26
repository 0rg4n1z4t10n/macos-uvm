#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
for f in files/*.tar.xz; do tar -xf "$f" --strip-components 2; done
mkdir licences
find share/doc \( -name "LICENSE*" -o -name "COPYRIGHT*" \) -type f | while read -r f; do n=${f#share/doc/}; cp "$f" "licences/${n//\//-}"; done
rm -rf files manifest.in share/doc etc
cat > env.sh <<'ENV'
export CARGO_HOME=${UVM_STATE:-/Volumes/uvmwork}/cargo
export PATH=$CARGO_HOME/bin:$PATH
ENV
