#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
[ ! -f files/stubs.tar ] || tar -xf files/stubs.tar
tar -xf files/*.tar.gz --strip-components 1
rm -rf files Contents/Home/man Contents/Home/lib/src.zip
# Drawing needs JavaRuntimeSupport, which recovery lacks: java starts with an empty stand-in for it (tools/stubs.py).
if [ -d stubs ]; then
  mv Contents/Home/bin/java Contents/Home/bin/java.bin
  printf '#!/bin/bash\nexport DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/java/stubs\nexec /Volumes/java/Contents/Home/bin/java.bin "$@"\n' > Contents/Home/bin/java
  chmod 755 Contents/Home/bin/java
fi
echo 'export JAVA_HOME=/Volumes/java/Contents/Home' > env.sh
