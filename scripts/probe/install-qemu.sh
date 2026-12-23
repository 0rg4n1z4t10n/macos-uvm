#!/bin/bash
# Copied from vmm/ci/install-qemu.sh (VMM work).
# QEMU for the Intel CI runner from MacPorts' binary archives (Homebrew stopped
# building Intel bottles, so it compiles QEMU and its whole toolchain).
set -euo pipefail
if command -v qemu-system-x86_64 >/dev/null; then qemu-system-x86_64 --version | head -1; exit 0; fi
major=$(sw_vers -productVersion | cut -d. -f1)
case $major in 15) name=Sequoia ;; 14) name=Sonoma ;; 26) name=Tahoe ;; *) name="" ;; esac
auth=(); [ -n "${GITHUB_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
url=$(curl -fsSL "${auth[@]}" https://api.github.com/repos/macports/macports-base/releases/latest 2>/dev/null |
  python3 -c "import json,sys; r=json.load(sys.stdin); print(next(a['browser_download_url'] for a in r['assets'] if a['name'].endswith('-$major-$name.pkg')))" 2>/dev/null) ||
  url=https://github.com/macports/macports-base/releases/download/v2.12.7/MacPorts-2.12.7-$major-$name.pkg
echo "MacPorts: $url"
curl -fsSL -o /tmp/macports.pkg "$url"
sudo installer -pkg /tmp/macports.pkg -target / >/dev/null
export PATH=/opt/local/bin:/opt/local/sbin:$PATH
echo /opt/local/bin >> "$GITHUB_PATH"
sudo port -N -q install qemu +target_x86_64 2>&1 | tail -5 || sudo port -N -q install qemu 2>&1 | tail -5
qemu-system-x86_64 --version | head -1
