#!/bin/bash
# Make the base disk for direct-boot.sh from this Mac's recovery image (vmm/ci/get-basesystem.sh):
#   mkbase.sh DIR     DIR/disk.img (HFS+, vmm/hostbase), DIR/boot.kc and DIR/boot-uuid (media=UUID)
# ROOTFS=apfs makes DIR/disk.cdr with mkrecovery.sh instead (slower to build and to start); its kernel
# collection and boot UUID are taken from the image by direct-boot.sh. PID1 (uvm, or uvm-init) applies to APFS.
# For a macOS build that vmm/guest/warm has no list for, it starts the image once to make the list, then makes the
# image again with it (WARMLIST=0: not). Commit the new list.
# LIBNETWORK=1, CACHE_HASHES and WARM go on to hostbase.sh (vmm/hostbase/hostfs.c, base-spec.sh); they apply to HFS+.
# SECURE=1 makes a base for UVM_VMM_SECURE=1: the library cache signed in one part with hashes for all of it, and libnetwork as Apple made it
# (CACHE_HASHES=all LIBNETWORK=1, HFS+), and launchd jobs for what a start with the checks on needs: amfid, trustd and dirhelper check
# developers' programs, our agent, net and dns go on under launchd (KEEP for hostbase/base-spec.sh, with plutil and awk). It stops unless
# DIR/BaseSystem.origin says that Apple's signature on the recovery image's chunklist was checked (get-basesystem.sh, or uvm itself).
# DIR/secure-base says so. Our process 1 and our signature on the cache stay (docs/boot-decisions.md, S6, S10).
# DIR/kernel-origin: the recovery image's SHA-256 and whether Apple's signature on it was checked, and the SHA-256 of Apple's kernel
# collection as it was before any change, the way back to the unchanged kernel.
# Apple's recovery image is an APFS container with a Preboot volume (this Mac's, and those inside Apple's updates from 11 on), or one HFS+
# volume with its kernel in the system folder (all to 10.15, and everything from Apple's recovery service); either makes a base.
# macOS 10.8 to 10.15 gets the guest programs of `make old`.
# direct-boot.sh patches NETKEY into its own copy of boot.kc. Needs sudo.
# PREBUILT=1 uses the guest programs and hostfs already built (an installed tree); VOLUMES=CMD lists a disk's APFS
# volumes in place of recovery/volumes.py, so that neither make nor python3 is needed.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../recovery/mount.sh"
[ $# -eq 1 ] || { sed -n '2,/^set /s/^# \{0,1\}//p' "$0" | grep -v '^set '; exit 2; }
mkdir -p "$1"; out=$(cd "$1" && pwd); cd "$out"
[ "${SECURE:-}" = 1 ] && CACHE_HASHES=all LIBNETWORK=1
[ "${PREBUILT:-}" = 1 ] || make -s -C "$here/../guest" > /dev/null
"$here/get-basesystem.sh"
if [ "${SECURE:-}" = 1 ] && ! grep -q "Apple's signature on its chunklist checked" BaseSystem.origin 2> /dev/null; then
  echo "SECURE=1 needs a recovery image whose chunklist Apple's signature was checked against: $(cat BaseSystem.origin 2> /dev/null || echo "BaseSystem.origin is missing")" >&2
  exit 1
fi
if [ "${ROOTFS:-hfs}" = apfs ]; then
  PID1=${PID1:-uvm} EARLY='' JOB="agent net dns" UNCOMPRESS="System/Library/dyld usr/lib/dyld" INSPECT=0 \
    "$here/../recovery/mkrecovery.sh" BaseSystem.cdr disk.cdr facts.txt
  exit
fi
[ "${PREBUILT:-}" = 1 ] || make -s -C "$here/../hostbase"
attached=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr)
dev=$(awk 'NR==1 {print $1}' <<< "$attached")
mnt=$(mktemp -d) pre=$(mktemp -d)
cleanup() { sudo umount "$mnt" "$pre" 2> /dev/null || true; hdiutil detach "$dev" > /dev/null 2>&1 || true; rmdir "$mnt" "$pre" 2> /dev/null || true; }
trap cleanup EXIT
vols=$(${VOLUMES:-python3 "$here/../recovery/volumes.py"} "$dev" || true)
if [ -n "$vols" ]; then
  preboot=$(awk -F'\t' '$2 == "Preboot" {print $1}' <<< "$vols")
  [ -z "$preboot" ] || mount_volume rdonly,nobrowse "$preboot" "$pre"
  mount_volume rdonly,nobrowse "$(awk -F'\t' '$2 != "Preboot" {print $1; exit}' <<< "$vols")" "$mnt"
else
  hfs=$(awk '/Apple_HFS/ {print $1; exit}' <<< "$attached")
  sudo mount -t hfs -o rdonly,nobrowse "${hfs:-$dev}" "$mnt"
fi
version=$(plutil -extract ProductVersion xml1 -o - "$mnt/System/Library/CoreServices/SystemVersion.plist" | sed -n 's/.*<string>\(.*\)<.*/\1/p')
[ -n "$version" ] || { echo "no macOS in BaseSystem.cdr" >&2; exit 1; }
kc=$(sudo find "$pre" -path "*/boot/System/Library/KernelCollections/BootKernelExtensions.kc" | head -1)
for f in KernelCollections/BootKernelExtensions.kc PrelinkedKernels/prelinkedkernel Caches/com.apple.kext.caches/Startup/kernelcache; do
  [ -n "$kc" ] || ! sudo test -f "$mnt/System/Library/$f" || kc=$mnt/System/Library/$f; done
[ -n "$kc" ] || { echo "no kernel for macOS $version in BaseSystem.cdr" >&2; exit 1; }
old=$(awk -v version="${version/#10.16*/11.0.1}" -v when=image -f "$here/../toggles/toggles.awk" "$here/../toggles/toggles.tsv" | sed -n 's/^OLD_GUEST=//p')
if [ -n "$old" ]; then
  [ "${SECURE:-}" != 1 ] || { echo "SECURE=1 is for macOS 11 and later, this is $version" >&2; exit 1; }
  [ "${PREBUILT:-}" = 1 ] || make -s -C "$here/../guest" old > /dev/null
fi
sudo cp "$kc" boot.kc.src && sudo chown "$(id -u)" boot.kc.src
{ cat BaseSystem.origin 2> /dev/null || echo "BaseSystem.dmg: origin not recorded"; kc=${kc#"$pre"}; echo "kernel collection ${kc#"$mnt"} sha256 $(shasum -a 256 boot.kc.src | cut -d' ' -f1)"; } > kernel-origin
KEEP=; [ "${SECURE:-}" = 1 ] && KEEP='amfid|MobileFileIntegrity|trustd|dirhelper|notifyd|syslogd|logd|cfprefsd|opendirectoryd|securityd|securityd_service|diskarbitrationd|coreservicesd|secinitd|containermanagerd|UserEventAgent'
image() {
  sudo env ROOT="$mnt" KERNEL="$out/boot.kc.src" ${KEEP:+KEEP="$KEEP"} ${LIBNETWORK:+LIBNETWORK=$LIBNETWORK} ${CACHE_HASHES:+CACHE_HASHES=$CACHE_HASHES} ${WARM:+WARM=$WARM} "$here/../hostbase/hostbase.sh" image "$out/hfs" recovery
  sudo chown -R "$(id -u)" "$out/hfs"
  mv hfs/disk.img hfs/image.json hfs/sources.sha256 . && mv hfs/boot.kc boot.kc && rm -rf hfs
  sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' image.json | head -1 > boot-uuid
}
image
build=$(plutil -extract ProductBuildVersion raw "$mnt/System/Library/CoreServices/SystemVersion.plist")
if [ -z "$old" ] && [ "${WARMLIST:-1}" = 1 ] && [ ! -f "$here/../guest/warm/$build.txt" ] && "$here/warmlist.sh" "$out" "$here/../guest/warm/$build.txt"; then image; fi
rm -f boot.kc.src secure-base
[ "${SECURE:-}" = 1 ] && echo "CACHE_HASHES=all LIBNETWORK=1" > secure-base
echo "$out/disk.img: $(cat boot-uuid)"
