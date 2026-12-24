#!/bin/bash
# Make the uvm recovery boot disk from this runner's recoveryOS and a data disk
# with the GitHub runner, and boot them in uvm-vmm. Needs FW and OSXKVM.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-vmm}; mkdir -p "$OUT"; cd "$OUT"
"$here/get-basesystem.sh"
"$here/../recovery/mkrecovery.sh" "$PWD/BaseSystem.cdr" "$PWD/uvmrec.cdr" "$PWD/recovery-facts.txt" || { echo "mkrecovery failed"; exit 1; }
cat recovery-facts.txt
data=$OUT/data; rm -rf "$data"; mkdir -p "$data/actions-runner"
url=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | python3 -c '
import json, sys
print(next(a["browser_download_url"] for a in json.load(sys.stdin)["assets"]
           if a["name"].startswith("actions-runner-osx-x64-") and a["name"].endswith(".tar.gz")))')
echo "runner: $url"
curl -fsSL "$url" | tar xz -C "$data/actions-runner"
printf '#!/bin/sh\necho "hello from the data disk: $0"\ntouch "$(dirname "$0")/written-by-guest" && echo "data disk writable"\n' > "$data/uvm-run.sh"
chmod +x "$data/uvm-run.sh"
rm -f data.cdr; hdiutil create -quiet -fs APFS -volname uvmdata -size 4g -layout GPTSPUD -format UDTO -srcfolder "$data" data
OUT=$PWD DISK=$PWD/uvmrec.cdr DISK2=$PWD/data.cdr RUNS=${RUNS:-"rec4:4G:4:--csr=0xFEF,--boot-args=serial=3,--log="} "$here/vmm-macos.sh"
