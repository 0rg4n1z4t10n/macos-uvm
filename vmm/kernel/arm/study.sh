#!/bin/bash
# Run by .github/workflows/arm-kernel.yml.
set -euo pipefail
cd "$(dirname "$0")"
image=https://updates.cdn-apple.com/2026FallFCS/b4fd2908-58c9-4027-b19b-0a631089ba22/UniversalMac_27.3.1_26C91_Restore.ipsw
t=$(mktemp -d)
python3 get_kernel.py "$image" "$t/kernel"
python3 kernel_facts.py "$t/kernel" profile-26C91.txt | head -26
python3 drivers.py "$t/kernel" "$t/list"
cc -O2 -Wall -I../../hv/src/include -o "$t/trim" trim.c ../../hv/src/lib/firmware/kctrim.c
echo "keys that the kernel doesn't read:"; "$t/trim" "$t/list"
echo "and USB, Bluetooth, Thunderbolt and HID devices:"; "$t/trim" "$t/list" 'IOUSB*,IOHID*,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*,AppleUSB*'
echo "== what is left"; python3 drivers.py - "$t/list.short"
