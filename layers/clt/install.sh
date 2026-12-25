#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
tar -xzf files/clt.tar.gz
sdk=$(cat files/sdk); rm -rf files
ln -sfn "$sdk" CommandLineTools/SDKs/MacOSX.sdk
chmod 755 bin/*
printf 'export DEVELOPER_DIR=/Volumes/clt/CommandLineTools SDKROOT=/Volumes/clt/CommandLineTools/SDKs/MacOSX.sdk\n' > env.sh
