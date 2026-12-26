#!/bin/bash
# Run by .github/workflows/arm-kernel.yml.
set -euo pipefail
cd "$(dirname "$0")"
image=https://updates.cdn-apple.com/2026FallFCS/b4fd2908-58c9-4027-b19b-0a631089ba22/UniversalMac_27.3.1_26C91_Restore.ipsw
t=$(mktemp -d)
python3 get_kernel.py "$image" "$t/kernel"
python3 kernel_facts.py "$t/kernel" profile-26C91.txt
