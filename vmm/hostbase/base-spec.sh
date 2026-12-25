#!/bin/bash
# Which files of this Mac make a microVM's system: prints a spec for hostfs.
#   base-spec.sh [full|small|recovery]
# recovery: all of Apple's recovery system, mounted at ROOT. The disk then has its library cache unpacked and
# signed again, like repack.sh's and mkrecovery.sh's, but no APFS, and launchd's job list as Apple made it.
# full: all of the host's system. For a VM that reads the host's files as it runs, where a file costs nothing.
# small: command line tools, their libraries and what those read. For an image that is copied.
# Env: ROOT (the system to take from, default the running one), GUEST (our guest programs, vmm/guest/build),
# EXTRA (a file with more lines for the spec), WARM (the list of what process 1 reads ahead, default guest/warm/BUILD.txt).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
what=${1:-full} root=${ROOT:-} guest=${GUEST:-$here/../guest/build}
line() { local IFS=$'\t'; printf '%s\n' "$*"; }
tree() { [ ! -d "$root$1" ] || line tree "$root$1" "${2:-$1}"; }
file() { [ ! -f "$root$1" ] || line file "$root$1" "$1"; }

# Ours. Apple's launchd stays beside it, for when a VM needs it (vmm/guest/README.md).
ours() {
  line ours
  file /sbin/launchd | sed 's|/sbin/launchd$|/sbin/launchd.apple|'
  line file "$guest/uvm-pid1" /sbin/launchd 755
  for f in uvm-init uvm-net uvm-ifname.dylib lookup; do [ ! -f "$guest/$f" ] || line file "$guest/$f" /usr/local/uvm/$f 755; done
  # What the first programs read (pid1.c), made for each build of macOS by ci/warmlist.sh; the host's library cache isn't recovery's.
  local warm=${WARM:-}; [ -n "$warm" ] || warm=$here/../guest/warm/$(sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$root/System/Library/CoreServices/SystemVersion.plist" 2> /dev/null || true)$([ "$what" = recovery ] || echo -host).txt
  [ ! -f "$warm" ] || line file "$warm" /usr/local/uvm/warm 644
  [ -z "${EXTRA:-}" ] || cat "$EXTRA"
}

line volume uvm
# Folders of the system volume that lead to the Data volume.
links() { [ "$what" != full ] || [ ! -f "$root/usr/share/firmlinks" ] || grep '^/usr/\|^/System/' "$root/usr/share/firmlinks"; }
while IFS=$'\t' read -r from to; do line skip "$root$from"; done < <(links)
[ "$what" = recovery ] || line skip "$root/System/Volumes"
if [ "${1:-}" = recovery ]; then
  line tree "$root" / all
  line drop /System/Library/dyld
  line cache "$root/System/Library/dyld" /System/Library/dyld
  line drop /.fseventsd
  ours; exit
fi
case ${1:-full} in
  full) for d in /bin /sbin /usr /System; do tree $d; done ;;
  small)
    for d in /bin /sbin /usr/bin /usr/sbin /usr/lib /usr/libexec /usr/share/{zoneinfo,zoneinfo.default,misc,terminfo,locale,icu,file,vim} \
      /System/Library/{OpenSSL,Perl,Security,Sandbox,Templates/Data,xpc,LaunchDaemons,OpenDirectory,DirectoryServices} \
      /System/Library/Extensions/System.kext /System/Library/Filesystems/{apfs,hfs}.fs; do tree $d; done
    for f in /System/Library/CoreServices/{SystemVersion.plist,systemversion.plist,SystemVersion.bundle/English.lproj/SystemVersion.strings}; do file $f; done ;;
  *) echo "base-spec.sh [full|small|recovery]" >&2; exit 64 ;;
esac

# Since macOS 13 the library cache and Safari's parts are on a disk image of their own (a cryptex), mounted here.
cryptex=/System/Volumes/Preboot/Cryptexes/OS
line drop /System/Cryptexes/OS
line drop /System/Cryptexes/App
if [ "${1:-full}" = full ]; then tree $cryptex /System/Cryptexes/OS; tree /System/Volumes/Preboot/Cryptexes/App /System/Cryptexes/App; fi
line drop /System/Cryptexes/OS/System/Library/dyld
line drop /System/Library/dyld
for d in $cryptex/System/Library/dyld /System/Library/dyld; do
  if [ -d "$root$d" ]; then line cache "$root$d" /System/Library/dyld; break; fi
done
line drop /System/Library/dyld/aot_shared_cache

# The folders that the kernel mounts on or looks for, and links to the Data volume, as Apple's recovery system has them.
for d in /System/Volumes/{Data,Preboot,VM,Update,Hardware,xarts,iSCPreboot} /Volumes /.vol /.nofollow /.resolve; do line dir $d; done
line dir /dev 555
while IFS=$'\t' read -r from to; do
  if [ "$from" = /usr/local ]; then line dir /usr/local; else line link "$from" "/System/Volumes/Data/$to"; fi
done < <(links)
for l in private Users Library Applications opt cores; do line link /$l System/Volumes/Data/$l; done
for l in etc tmp var; do line link /$l private/$l; done

ours
