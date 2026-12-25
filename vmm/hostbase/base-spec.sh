#!/bin/bash
# Which files of this Mac make a microVM's system: prints a spec for hostfs.
#   base-spec.sh [full|small|recovery]
# recovery: all of Apple's recovery system, mounted at ROOT. The disk then has its library cache unpacked and
# signed again, like repack.sh's and mkrecovery.sh's, but no APFS. launchd starts none of Apple's jobs but those KEEP names:
# the others' files are in System/Library/LaunchDaemons.uvm-disabled (and LaunchAgents.uvm-disabled), where layers of services
# take them from, and its job cache keeps only ours and KEEP's, as recovery/launchd-edit.py --keep leaves an APFS disk.
# Up to macOS 10.15 there is no such cache, and process 1 writes to the system volume: it gets free space, our programs
# come from guest/build/old (make old), and launchd's jobs stay as Apple made them unless KEEP is set.
# full: all of the host's system. For a VM that reads the host's files as it runs, where a file costs nothing.
# small: command line tools, their libraries and what those read. For an image that is copied.
# Env: ROOT (the system to take from, default the running one), GUEST (our guest programs, vmm/guest/build),
# EXTRA (a file with more lines for the spec), WARM (the list of what process 1 reads ahead, default guest/warm/BUILD.txt),
# KEEP (recovery: an extended regular expression; Apple's jobs whose label matches it stay in launchd's job cache and in
# System/Library/LaunchDaemons and LaunchAgents, for mkbase.sh's SECURE=1; default none), JOB (recovery: our jobs that launchd
# gets, default "agent net dns"), WORK (recovery: a folder for the files it changes, which have to stay until hostfs has read
# them; default a new one in TMPDIR).
# Needs nothing a Mac lacks without Xcode's tools: plutil, awk, grep, find.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=${ROOT:-} old=
if [ "${1:-}" = recovery ]; then
  case $(sed -n '/<key>ProductVersion</{n;s/.*<string>\(.*\)<.*/\1/p;}' "$root/System/Library/CoreServices/SystemVersion.plist" 2> /dev/null) in 10.*) old=1 ;; esac
fi
guest=${GUEST:-$here/../guest/build${old:+/old}}
line() { local IFS=$'\t'; printf '%s\n' "$*"; }
tree() { [ ! -d "$root$1" ] || line tree "$root$1" "${2:-$1}"; }
file() { [ ! -f "$root$1" ] || line file "$root$1" "$1"; }

# Ours. Apple's launchd stays beside it, for when a VM needs it (vmm/guest/README.md).
ours() {
  file /sbin/launchd | sed 's|/sbin/launchd$|/sbin/launchd.apple|'
  line file "$guest/uvm-pid1" /sbin/launchd 755
  for f in uvm-init uvm-net uvm-ifname.dylib lookup; do [ ! -f "$guest/$f" ] || line file "$guest/$f" /usr/local/uvm/$f 755; done
  # What the first programs read (pid1.c), made for each build of macOS by ci/warmlist.sh.
  local warm; warm=${WARM:-$here/../guest/warm/$(sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$root/System/Library/CoreServices/SystemVersion.plist" 2> /dev/null || true).txt}
  [ ! -f "$warm" ] || line file "$warm" /usr/local/uvm/warm 644
  [ -z "${EXTRA:-}" ] || cat "$EXTRA"
}

kept_jobs='^com\.github\.uvm\.'"${KEEP:+|$KEEP}"
keeps() { [ -n "$1" ] && printf '%s\n' "$1" | grep -Eq -- "$kept_jobs"; }

# CACHE OUT JOB...: launchd's job cache without the jobs that keeps() doesn't take, with JOBs in its LaunchDaemons.
# An entry without a label isn't a job, and stays.
launchd_cache() {
  local in=$1 out=$2 j; shift 2
  for j; do
    printf '\t\t<key>/System/Library/LaunchDaemons/%s</key>\n' "${j##*/}"
    plutil -convert xml1 -o - "$j" | awk '/^<dict>$/, /^<\/dict>$/ {print "\t\t" $0}'
  done > "$out.ours"
  plutil -convert xml1 -o - "$in" | KEPT="$kept_jobs" awk -v ours="$out.ours" '
    function add(l) { while ((getline l < ours) > 0) print l; close(ours) }
    function flush(i) {
      if (n && !(entry[2] == "\t\t<dict>" && label != "" && label !~ ENVIRON["KEPT"])) for (i = 1; i <= n; i++) print entry[i]
      n = 0; label = ""; next_label = 0
    }
    /^\t<key>.*<\/key>$/ { flush(); section = substr($0, 7, length($0) - 12); print; next }
    /^\t<dict>$/ { flush(); inside = 1; print; next }
    /^\t<dict\/>$/ && section == "LaunchDaemons" { print "\t<dict>"; add(); print "\t</dict>"; next }
    /^\t<\/dict>$/ { flush(); if (inside && section == "LaunchDaemons") add(); inside = 0; print; next }
    inside && /^\t\t<key>/ { flush(); entry[++n] = $0; next }
    n {
      entry[++n] = $0
      if (next_label) { label = $0; sub(/^\t\t\t<string>/, "", label); sub(/<\/string>$/, "", label); next_label = 0 }
      else if ($0 == "\t\t\t<key>Label</key>") next_label = 1
      next
    }
    { print }' > "$out.xml"
  awk '/^\t\t\t<key>Label<\/key>$/ {getline; sub(/^\t\t\t<string>/, ""); sub(/<\/string>$/, ""); print}' "$out.xml" | while read -r j; do
    keeps "$j" || { echo "base-spec.sh: $in keeps the job $j" >&2; exit 1; }
  done
  plutil -convert binary1 -o "$out" "$out.xml"
  rm "$out.ours" "$out.xml"
  touch -r "$in" "$out"
}

# Apple's jobs that KEEP names (none by default), ours for the hand-over to launchd (guest/init.c), and what launchd runs at
# its start for our RAM Data volume.
jobs() {
  local work=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/uvm-base.XXXXXX")} d f xml j ours
  mkdir -p "$work"; ours=()
  for j in ${JOB:-agent net dns}; do ours+=("$here/../recovery/com.github.uvm.$j.plist"); done
  for d in LaunchDaemons LaunchAgents; do
    [ -d "$root/System/Library/$d" ] || continue
    line drop "/System/Library/$d"
    line tree "$root/System/Library/$d" "/System/Library/$d.uvm-disabled" all
    line dir "/System/Library/$d"
    [ -n "${KEEP:-}" ] || continue
    for f in "$root/System/Library/$d"/*; do
      [ -f "$f" ] || continue
      if xml=$(plutil -convert xml1 -o - "$f" 2> /dev/null) && ! keeps "$(printf '%s\n' "$xml" | awk '/^\t<key>Label<\/key>$/ {getline; sub(/^\t<string>/, ""); sub(/<\/string>$/, ""); print; exit}')"; then
        continue
      fi
      line file "$f" "/System/Library/$d/${f##*/}" 644
      line drop "/System/Library/$d.uvm-disabled/${f##*/}"
    done
  done
  for f in "${ours[@]}"; do line file "$f" "/System/Library/LaunchDaemons/${f##*/}" 644; done
  if [ -f "$root/System/Library/xpc/launchd.plist" ]; then
    launchd_cache "$root/System/Library/xpc/launchd.plist" "$work/launchd.plist" "${ours[@]}"
    line file "$work/launchd.plist" /System/Library/xpc/launchd.plist 644
  fi
  if [ -d "$root/System/Library/Templates/Data" ]; then
    (cd "$root/System/Library/Templates/Data" && find . -type d ! -path './private/etc*' -print0) > "$work/folders"
    touch -r "$root/System/Library/Templates/Data" "$work/folders"
    line file "$work/folders" /usr/local/uvm/folders 644
  fi
  (cd "$root/" && find System/Library/Filesystems/apfs.fs usr/libexec -name apfs_boot_util 2> /dev/null || true; ls usr/libexec/cc_fips_test usr/sbin/BootCacheControl 2> /dev/null || true) |
    while read -r f; do line file "$root/usr/bin/true" "/$f" 755; done
  line file "$here/../recovery/datavolume.sh" /usr/libexec/rc.temporaryDataVolume.sh 755
  line file "$here/../recovery/rc.cdrom.sh" /System/Library/Templates/Data/private/etc/rc.cdrom.sh 555
}

line volume uvm
if [ "${1:-}" = recovery ]; then
  line tree "$root" / all
  [ -z "$old" ] || line room 1024
  line drop /System/Library/dyld
  if [ -z "$old" ] || [ -d "$root/System/Library/dyld" ]; then line cache "$root/System/Library/dyld" /System/Library/dyld; fi
  line drop /.fseventsd
  if [ -z "$old" ] || [ -n "${KEEP:-}" ]; then jobs; fi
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
for l in private Users Library Applications opt cores; do line link /$l System/Volumes/Data/$l; done
for l in etc tmp var; do line link /$l private/$l; done

ours
