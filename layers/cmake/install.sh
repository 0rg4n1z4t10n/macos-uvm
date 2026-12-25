#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
tar -xf files/cmake-*.tar.gz --strip-components 3
unzip -q files/ninja-mac.zip -d bin
rm -rf files Frameworks MacOS PlugIns Resources Info.plist PkgInfo CodeResources _CodeSignature bin/cmake-gui doc man
