#!/bin/bash
# Runs in the VM, in the layer's folder.
set -euo pipefail
cd "$UVM_DATA"
tar -xf files/node-*.tar.xz --strip-components 1
rm -rf files CHANGELOG.md README.md share/doc
cat > env.sh <<'ENV'
export npm_config_cache=${UVM_STATE:-/Volumes/uvmwork}/npm/cache npm_config_prefix=${UVM_STATE:-/Volumes/uvmwork}/npm npm_config_update_notifier=false
export PATH=$npm_config_prefix/bin:$PATH
ENV
