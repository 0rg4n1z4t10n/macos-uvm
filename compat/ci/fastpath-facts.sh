#!/bin/bash
# What our fast start would find in a version's recovery image. Reads Apple's
# files on Linux, runs none of them, keeps nothing. fastpath-facts.sh VERSION
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); v=$1
. "$here/unpack-recovery.sh"
python3 -I "$here/fastpath_facts.py" "$root" "$d/work"
kc=$(find "$root" -name BootKernelExtensions.kc -size +1M | head -1)
if [ -n "$kc" ]; then
  curl -fsS -o "$d/netkey.py" https://raw.githubusercontent.com/0rg4n1z4t10n/macos-uvm/claude/project-thread-zzi2w0/vmm/guest/netkey.py
  echo "FACT netkey.py: $(python3 -I "$d/netkey.py" "$kc" com.apple.security.uvm-names-network-interfaces 2>&1 | tail -1 | sed 's|.*: ||')"
fi
