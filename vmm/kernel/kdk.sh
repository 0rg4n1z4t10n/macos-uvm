#!/bin/bash
# Install Apple's Kernel Debug Kit for macOS 15.8.3 (24H241) on this CI runner from
# Dortania's copy, only if the package carries Apple's own signature.
# Prints KDKROOT=<path> last. For throwaway runners: nothing from the kit may
# leave the machine (repo, releases, artifacts, caches, log branches).
set -euo pipefail
url=https://github.com/dortania/KdkSupportPkg/releases/download/24H241/Kernel_Debug_Kit_15.8.3_build_24H241.dmg
kdk=/Library/Developer/KDKs/KDK_15.8.3_24H241.kdk
if [ ! -d "$kdk" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] || { echo "kdk.sh: only for CI runners" >&2; exit 1; }
  tmp=$(mktemp -d); mnt=$tmp/mnt; mkdir "$mnt"
  curl -fsSL --retry 5 --connect-timeout 60 -o "$tmp/kdk.dmg" "$url"
  echo "size $(stat -f %z "$tmp/kdk.dmg") sha256 $(shasum -a 256 "$tmp/kdk.dmg" | cut -d' ' -f1)" >&2
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mnt" "$tmp/kdk.dmg"
  trap 'hdiutil detach -force -quiet "$mnt" 2>/dev/null || true; rm -rf "$tmp"' EXIT
  ls "$mnt" >&2
  pkg=$mnt/KernelDebugKit.pkg
  sig=$(pkgutil --check-signature "$pkg" || true)
  echo "$sig" >&2
  echo "$sig" | grep -q "Status: signed Apple Software" && echo "$sig" | grep -q "Apple Root CA" ||
    { echo "kdk.sh: NOT SIGNED BY APPLE; nothing installed" >&2; exit 2; }
  sudo installer -pkg "$pkg" -target / >&2
fi
[ -d "$kdk/System/Library/Extensions" ] || { echo "kdk.sh: $kdk missing"; ls /Library/Developer/KDKs; exit 1; } >&2
echo "KDKROOT=$kdk"
