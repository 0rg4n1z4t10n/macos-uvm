#!/bin/bash
# updatedisk.sh VERSION OUT.raw: a test disk for a version that Apple offers no
# installer for (10.4 to 10.6), made only from Apple's combo update for it. The
# update holds the kernel, launchd, libSystem and nearly every kext, but not
# the files that never changed since x.0, so this isn't a usable system: it
# shows whether the kernel, the drivers and launchd run in our VMs.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
ver=$1 out=$2
url=$(python3 -c 'import json,sys; print(next(v["update"] for v in json.load(open(sys.argv[1])) if v["version"]==sys.argv[2]))' "$here/../versions.json" "$ver")
detach() { # volumes stay busy for a moment (fseventsd, Spotlight)
  sync
  for i in 1 2 3 4 5 6; do
    mount | grep -qF " on $(cd "$1/.." && pwd -P)/$(basename "$1") " || return 0
    if [ "$i" -lt 5 ]; then hdiutil detach -quiet "$1" || true; else hdiutil detach -force "$1" || true; fi
    sleep 2
  done
  echo "still mounted: $1"; return 1
}
d=$(mktemp -d); trap 'for m in vol dmg; do hdiutil detach -quiet "$d/$m" -force 2>/dev/null || true; done; sudo rm -rf "$d"' EXIT
f=$d/$(basename "$url"); curl -fsSL -o "$f" "$url"
hdiutil create -quiet -size 2g -fs HFS+ -layout GPTSPUD -volname "Legacy$ver" "$d/disk.dmg"
hdiutil attach -quiet -nobrowse -owners on -mountpoint "$d/vol" "$d/disk.dmg"
sudo mkdir -p "$d/vol/.fseventsd" && sudo touch "$d/vol/.metadata_never_index" "$d/vol/.fseventsd/no_log"
mkdir -p "$d/x"
# enough to load drivers and run a shell script
want=('./mach_kernel*' './bin/*' './sbin/*' './usr/bin/*' './usr/sbin/*' './usr/lib/*' './usr/standalone/*' './private/*' './System/Library/Extensions/*'
      './System/Library/CoreServices/boot.efi' './System/Library/CoreServices/SystemVersion*' './System/Library/Frameworks/CoreFoundation.framework/*'
      './System/Library/Frameworks/IOKit.framework/*' './System/Library/Frameworks/CoreServices.framework/*' './System/Library/Frameworks/Security.framework/*'
      './System/Library/Frameworks/SystemConfiguration.framework/*')
case $f in
  *.tar)
    tar -C "$d/x" -xf "$f"
    find "$d/x" -name '*.pkg.tar' | while read -r t; do tar -C "$d/x" -xf "$t"; done
    find "$d/x" -name '*.pax.gz' | while read -r p; do gzip -dc "$p" | (cd "$d/vol" && sudo cpio -idm --quiet "${want[@]}" || true); done ;;
  *.dmg)
    mkdir "$d/dmg"; hdiutil attach -quiet -nobrowse -readonly -mountpoint "$d/dmg" "$f"
    pkg=$(find "$d/dmg" -maxdepth 1 -name '*.pkg' | head -1)
    pkgutil --expand "$pkg" "$d/x/pkg"
    find "$d/x/pkg" -name Payload | while read -r p; do gzip -dc "$p" | (cd "$d/vol" && sudo cpio -idm --quiet "${want[@]}" || true); done
    detach "$d/dmg" ;;
esac
rm -f "$f"
for n in mach_kernel sbin/launchd usr/lib/dyld usr/lib/libSystem.B.dylib bin/sh; do [ -f "$d/vol/$n" ] || echo "missing from the update: $n"; done
sudo mkdir -p "$d/vol"/{dev,Volumes,Library/Preferences/SystemConfiguration,private/{etc,tmp,var/{db,log,run,tmp,vm}}}
for l in etc tmp var; do [ -e "$d/vol/$l" ] || sudo ln -s "private/$l" "$d/vol/$l"; done
if [ ! -f "$d/vol/System/Library/CoreServices/boot.efi" ]; then
  b=$(sudo find "$d/vol" -name boot.efi | head -1); [ -n "$b" ] && sudo cp "$b" "$d/vol/System/Library/CoreServices/boot.efi"
fi
sudo tee "$d/vol/Library/Preferences/SystemConfiguration/com.apple.Boot.plist" > /dev/null <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple Computer//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Kernel</key><string>mach_kernel</string><key>Kernel Flags</key><string></string></dict></plist>
P
if [ "$ver" = 10.4 ]; then
  # 10.4.11's update leaves out IOACPIFamily altogether; 10.5.8's is the nearest Apple serves.
  url=$(python3 -c 'import json,sys; print(next(v["update"] for v in json.load(open(sys.argv[1])) if v["version"]=="10.5"))' "$here/../versions.json")
  curl -fsSL -o "$d/next.dmg" "$url"; mkdir -p "$d/dmg" "$d/next"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$d/dmg" "$d/next.dmg"
  pkgutil --expand "$(find "$d/dmg" -maxdepth 1 -name '*.pkg' | head -1)" "$d/x/next"
  detach "$d/dmg"; rm "$d/next.dmg"
  find "$d/x/next" -name Payload | while read -r p; do gzip -dc "$p" | (cd "$d/next" && cpio -idm './System/Library/Extensions/IOACPIFamily.kext*' 2> /dev/null) || true; done
  sudo cp -R "$d/next/System/Library/Extensions/IOACPIFamily.kext" "$d/vol/System/Library/Extensions/"
fi
# the booter reads every driver through the firmware, one small file at a time
(cd "$d/vol/System/Library/Extensions" && sudo rm -rf NVDA* NVD* GeForce* ATI* AMD* AppleIntelGMA* AppleIntelHD* AppleIntelIntegrated* IO80211* AirPort* *Audio* *HDA* \
  IOBluetooth* *Modem* *Wacom* *Printer* iPod* webdav* smbfs* afpfs* autofs* *RAID* *Raid* ATTO* Arcmsr* Promise* HighPoint* ufs* udf* cd9660* cddafs* ntfs* \
  msdos* exfat* nfs* IOFireWire* AppleFW* IOSerial* Oxford* IOSCSIParallel* AppleUSB{Audio,Modem,Ethernet,Display,MergeNub}* AppleMobile* AppleBluetooth*)
ls "$d/vol/System/Library/Extensions" | wc -l
case $ver in 10.4) darwin=8 ;; 10.5) darwin=9 ;; *) darwin=10 ;; esac
python3 "$here/kextplists.py" "$d/plists" "$darwin"
(cd "$d/plists" && find . -name Info.plist) | while read -r p; do
  k=$d/vol/System/Library/Extensions/${p#./}; b=$(dirname "$k")
  [ -d "$b" ] && [ ! -f "$k" ] && { echo "Info.plist added: ${p#./}"; sudo cp "$d/plists/$p" "$k"; }
done
# the first process after launchd says so on the console, then stays there
sudo tee "$d/vol/private/etc/rc" > /dev/null <<'P'
#!/bin/sh
echo "UVM-RC-STARTED $(/usr/bin/uname -a)" > /dev/console
/usr/bin/sw_vers > /dev/console
while :; do /bin/sleep 5; echo "UVM-RC-ALIVE" > /dev/console; done
P
sudo chmod 755 "$d/vol/private/etc/rc"
sudo chown -R root:wheel "$d/vol/System/Library/Extensions" "$d/vol/mach_kernel"
sudo chmod -R go-w "$d/vol/System/Library/Extensions"
sudo touch "$d/vol/System/Library/Extensions"
sudo bless --folder "$d/vol/System/Library/CoreServices" --file "$d/vol/System/Library/CoreServices/boot.efi" 2>&1 || true
ls -la "$d/vol" "$d/vol/System/Library/CoreServices/boot.efi"; file "$d/vol/System/Library/CoreServices/boot.efi" "$d/vol/mach_kernel"
detach "$d/vol"
for _ in 1 2 3 4 5; do hdiutil convert "$d/disk.dmg" -format UDTO -o "$d/raw" && break; rm -f "$d/raw.cdr"; sleep 5; done
mv "$d/raw.cdr" "$out"
