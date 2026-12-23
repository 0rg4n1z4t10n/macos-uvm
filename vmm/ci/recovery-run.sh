#!/bin/bash
# Build the uvm recovery image from this runner's recoveryOS, with the GitHub
# runner in it, and boot it in uvm-vmm. Needs FW and OSXKVM.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-vmm}; mkdir -p "$OUT"; cd "$OUT"
"$here/get-basesystem.sh"
payload=$OUT/payload; sudo rm -rf "$payload"; mkdir -p "$payload/actions-runner"
url=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | python3 -c '
import json, sys
print(next(a["browser_download_url"] for a in json.load(sys.stdin)["assets"]
           if a["name"].startswith("actions-runner-osx-x64-") and a["name"].endswith(".tar.gz")))')
echo "runner: $url"
curl -fsSL "$url" | tar xz -C "$payload/actions-runner"
"$here/../recovery/mkrecovery.sh" "$PWD/BaseSystem.cdr" "$PWD/uvmrec.cdr" "$PWD/recovery-facts.txt" "$payload" || { echo "mkrecovery failed"; exit 1; }
cat recovery-facts.txt
DISK=$PWD/uvmrec.cdr RUNS=${RUNS:-"rec4:4G:4:--csr=0xFEF,--boot-args=serial=3,--log="} "$here/vmm-macos.sh"
