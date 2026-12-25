#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
tar -xf files/*.tar.gz --strip-components 1
rm -rf files Contents/Home/man Contents/Home/lib/src.zip
echo 'export JAVA_HOME=/Volumes/java/Contents/Home' > env.sh
