#!/bin/bash
# In the VM: the app of files/app.tar into the layer, and a command that starts it on its stand-ins. app-install.sh LAYER COMMAND PROGRAM [ARGUMENT...]
set -euo pipefail
layer=/Volumes/$1 name=$2 program=$3; shift 3
cd "$UVM_DATA"
tar -xf files/app.tar; rm -rf files
mkdir -p bin
{
  echo '#!/bin/bash'
  [ ! -d stubs ] || echo "export DYLD_FALLBACK_FRAMEWORK_PATH=$layer/stubs DYLD_FALLBACK_LIBRARY_PATH=$layer/stubs:/usr/lib"
  printf 'exec "%s"' "$layer/$program"; [ $# = 0 ] || printf ' "%s"' "${@//\"/}"; echo ' "$@"'
} > "bin/$name"
chmod 755 "bin/$name"
