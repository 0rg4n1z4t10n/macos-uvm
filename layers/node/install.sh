#!/bin/bash
# Runs in the VM, in the layer's folder.
set -euo pipefail
cd "$UVM_DATA"
tar -xf files/node-*.tar.xz --strip-components 1
rm -rf files CHANGELOG.md README.md share/doc
# Setting process.title, which npm does first, asks Apple's LaunchServices, which ends the program when its service isn't there. Defining
# the property sets the title too, so it is deleted first.
printf "delete process.title;\nObject.defineProperty(process, 'title', { value: 'node', writable: true, enumerable: true });\n" > no-title.js
cat > env.sh <<'ENV'
export npm_config_cache=${UVM_STATE:-/Volumes/uvmwork}/npm/cache npm_config_prefix=${UVM_STATE:-/Volumes/uvmwork}/npm npm_config_update_notifier=false
export PATH=$npm_config_prefix/bin:$PATH NODE_OPTIONS="--require=/Volumes/node/no-title.js ${NODE_OPTIONS:-}"
ENV
