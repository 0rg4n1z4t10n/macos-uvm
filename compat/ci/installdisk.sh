#!/bin/bash
# installdisk.sh VERSION OUT.raw [SIZE]: an installed system without running
# the installer, for the versions whose installer is a set of plain packages on
# an InstallESD image (10.7 to 10.12, Apple's InstallMacOSX.dmg/InstallOS.dmg).
# Unpacks the packages on this Mac, takes the kernel cache from the same
# build's recovery image, and adds a user, uvm-agent and a boot marker.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
ver=$1 out=$2 gb=${3:-9} t0=$SECONDS ram=""
field() { python3 -c 'import json,sys; print(next(v for v in json.load(open(sys.argv[1])) if v["version"]==sys.argv[2]).get(sys.argv[3],""))' "$here/../versions.json" "$ver" "$1"; }
url=$(field installer); [ -n "$url" ] || { echo "no InstallESD installer for $ver"; exit 1; }
detach() { # volumes stay busy for a moment (fseventsd, Spotlight)
  sync
  for i in 1 2 3 4 5 6; do
    mount | grep -qF " on $(cd "$1/.." && pwd -P)/$(basename "$1") " || return 0
    if [ "$i" -lt 5 ]; then hdiutil detach -quiet "$1" || true; else hdiutil detach -force "$1" || true; fi
    sleep 2
  done
  echo "still mounted: $1"; return 1
}
d=$(mktemp -d "${WORK:-/tmp}/inst.XXXX")
cleanup() { for m in vol esd dmg rec; do hdiutil detach -quiet "$d/$m" -force 2>/dev/null || true; done; [ -z "$ram" ] || hdiutil detach -quiet "$ram" -force || true; sudo rm -rf "$d"; }
trap cleanup EXIT
mkdir "$d"/{vol,esd,dmg,rec,x}
curl -fsSL -o "$d/install.dmg" "$url"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$d/dmg" "$d/install.dmg"
pkg=$(find "$d/dmg" -maxdepth 1 -name '*.pkg' | head -1)
(cd "$d/x" && xar -xf "$pkg" && find . -maxdepth 3 | head)
esd=$(find "$d/x" -name InstallESD.dmg | head -1)
if [ -z "$esd" ]; then
  p=$(find "$d/x" -name Payload | head -1); mkdir "$d/y"; ditto -x -z "$p" "$d/y"; esd=$(find "$d/y" -name InstallESD.dmg | head -1)
fi
detach "$d/dmg"; rm -f "$d/install.dmg"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$d/esd" "$esd"
echo "installer unpacked after $((SECONDS - t0)) s"; ls "$d/esd" "$d/esd/Packages" | head -60
# hundreds of thousands of small files: in memory this takes minutes, on the runner's disk most of an hour
ram=$(hdiutil attach -nomount "ram://$((gb * 2097152))" | awk '{print $1}' | head -1)
diskutil quiet partitionDisk "$ram" GPT HFS+ "Macintosh HD" R
diskutil quiet unmountDisk "$ram"
diskutil quiet mount -mountPoint "$d/vol" "$(diskutil list "$ram" | awk '/Macintosh HD/{print $NF}')"
sudo diskutil quiet enableOwnership "$d/vol"
sudo mkdir -p "$d/vol/.fseventsd" && sudo touch "$d/vol/.metadata_never_index" "$d/vol/.fseventsd/no_log"
python3 "$here/fetch.py" "$ver" "$d"; hdiutil attach -quiet -nobrowse -readonly -mountpoint "$d/rec" "$d/recovery.dmg"
# BaseSystemResources has no payload, only a list: Apple's installer copies those files from the recovery system
rm -rf "$d/p"
if [ -f "$d/esd/Packages/BaseSystemResources.pkg" ] && pkgutil --expand "$d/esd/Packages/BaseSystemResources.pkg" "$d/p" && bom=$(find "$d/p" -name Bom | head -1) && [ -n "$bom" ]; then
  echo "BaseSystemResources lists $(lsbom -s "$bom" | wc -l) entries"; sudo ditto --bom "$bom" "$d/rec" "$d/vol"
  echo "copied from recovery after $((SECONDS - t0)) s"
fi
for p in BaseSystemBinaries BaseSystemResources OSInstall Essentials EssentialSystemSoftware BSD AdditionalEssentials AdditionalSystemVoices CoreLSKD MediaFiles MediaFilesCDSupport Core CoreAppl X11redirect SmileData; do
  f=$d/esd/Packages/$p.pkg; [ -f "$f" ] || continue
  rm -rf "$d/p"; pkgutil --expand "$f" "$d/p" || { echo "$p: cannot expand"; continue; }
  if find "$d/p" -maxdepth 3 -name Payload -exec head -c 4 {} \; | grep -q pbzx; then
    rm -rf "$d/p"; sudo pkgutil --expand-full "$f" "$d/p"
    find "$d/p" -maxdepth 3 -name Payload | while read -r pl; do sudo ditto "$pl" "$d/vol"; done
  else
    find "$d/p" -maxdepth 3 -name Payload | while read -r pl; do sudo ditto -x -z "$pl" "$d/vol"; done
  fi
  sudo rm -rf "$d/p"; echo "$p unpacked after $((SECONDS - t0)) s"
done
for k in System/Library/Caches/com.apple.kext.caches/Startup/kernelcache System/Library/PrelinkedKernels/prelinkedkernel; do
  [ -f "$d/rec/$k" ] && { sudo mkdir -p "$(dirname "$d/vol/$k")"; sudo cp "$d/rec/$k" "$d/vol/$k"; echo "kernel cache from recovery: $k"; }
done
# Apple's installer writes these itself, last
for k in boot.efi SystemVersion.plist PlatformSupport.plist; do
  k=System/Library/CoreServices/$k
  [ -e "$d/vol/$k" ] || [ ! -f "$d/rec/$k" ] || { sudo cp -p "$d/rec/$k" "$d/vol/$k"; echo "from recovery: $k"; }
done
for k in master.passwd passwd group hosts services protocols shells ttys localtime; do
  [ -e "$d/vol/private/etc/$k" ] || [ ! -e "$d/rec/private/etc/$k" ] || { sudo cp -a "$d/rec/private/etc/$k" "$d/vol/private/etc/$k"; echo "from recovery: private/etc/$k"; }
done
for k in mach_kernel bin/bash sbin/launchd usr/lib/dyld System/Library/CoreServices/loginwindow.app private/etc/passwd System/Library/LaunchDaemons/com.apple.{kextd,configd,syslogd,securityd,diskarbitrationd}.plist "System/Library/Extensions/Dont Steal Mac OS X.kext"; do [ -e "$d/vol/$k" ] || echo "missing: $k"; done
sudo DIAG="${DIAG:-}" "$here/prepare-guest.sh" "$d/vol" "$WORK/uvm-agent-10.6"
# the booter only takes a kernel cache dated one second after the newer of the kernel and the driver folder
sudo python3 - "$d/vol" <<'P'
import os, sys
v = sys.argv[1]
new = max(int(os.stat(os.path.join(v, p)).st_mtime) for p in ("mach_kernel", "System/Library/Extensions", "System/Library/Kernels/kernel") if os.path.exists(os.path.join(v, p)))
for c in ("System/Library/Caches/com.apple.kext.caches/Startup/kernelcache", "System/Library/PrelinkedKernels/prelinkedkernel"):
    if os.path.exists(os.path.join(v, c)):
        os.utime(os.path.join(v, c), (new + 1, new + 1))
P
sudo bless --folder "$d/vol/System/Library/CoreServices" --file "$d/vol/System/Library/CoreServices/boot.efi" || true
grep -A1 -E "ProductVersion|ProductBuild" "$d/vol/System/Library/CoreServices/SystemVersion.plist" | grep string
df -h "$d/vol" | tail -1
diskutil quiet unmountDisk "$ram" || diskutil unmountDisk force "$ram"
sudo dd if="${ram/disk/rdisk}" of="$out" bs=4m 2>&1 | tail -1; sudo chown "$(id -u)" "$out"
echo "disk ready after $((SECONDS - t0)) s"
