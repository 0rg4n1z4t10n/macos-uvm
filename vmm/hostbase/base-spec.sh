#!/bin/bash
# Which files of this Mac make a microVM's system: prints a spec for hostfs.
#   base-spec.sh [full|small|recovery]
# launchd starts none of Apple's jobs: their files are in System/Library/LaunchDaemons.uvm-disabled (and LaunchAgents.uvm-disabled),
# where layers of services take them from, and its job cache keeps only ours, as recovery/launchd-edit.py --keep '^com\.github\.uvm\.'
# leaves an APFS disk.
# recovery: all of Apple's recovery system, mounted at ROOT. The disk then has its library cache unpacked and
# signed again, like repack.sh's and mkrecovery.sh's, but no APFS.
# Up to macOS 10.15 there is no such cache, and process 1 writes to the system volume: it gets free space, and our
# programs come from guest/build/old (make old). Apple's job files and launchd's list stay as they are there.
# full: all of the host's system. For a VM that reads the host's files as it runs, where a file costs nothing.
# small: command line tools, their libraries and what those read. For an image that is copied.
# Env: ROOT (the system to take from, default the running one), GUEST (our guest programs, vmm/guest/build),
# EXTRA (a file with more lines for the spec), WARM (the list of what process 1 reads ahead, default guest/warm/BUILD.txt),
# KEEP (an extended regular expression: those of Apple's jobs whose label matches it stay, as mkbase.sh's SECURE=1 needs), JOB (which of our
# jobs, default "agent net dns"), WORK (a folder for the files it changes, which have to stay until hostfs has read them; default a new one in TMPDIR).
# Needs nothing a Mac lacks without Xcode's tools: plutil, awk, grep, find.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
what=${1:-full} root=${ROOT:-} old=
if [ "${1:-}" = recovery ]; then
  version=$(sed -n '/<key>ProductVersion</{n;s/.*<string>\(.*\)<.*/\1/p;}' "$root/System/Library/CoreServices/SystemVersion.plist" 2> /dev/null || true)
  old=${OLD_GUEST-$(awk -v version="$version" -v when=image -f "$here/../toggles/toggles.awk" "$here/../toggles/toggles.tsv" | sed -n 's/^OLD_GUEST=//p')}
fi
guest=${GUEST:-$here/../guest/build${old:+/old}}
line() { local IFS=$'\t'; printf '%s\n' "$*"; }
tree() { [ ! -d "$root$1" ] || line tree "$root$1" "${2:-$1}"; }
file() { [ ! -f "$root$1" ] || line file "$root$1" "$1"; }

ours() {
  line file "$guest/uvm-pid1" /sbin/launchd 755
  for f in uvm-init uvm-net uvm-ifname.dylib lookup; do [ ! -f "$guest/$f" ] || line file "$guest/$f" /usr/local/uvm/$f 755; done
  # What the first programs read (pid1.c), made for each build of macOS by ci/warmlist.sh; the host's library cache isn't recovery's.
  local warm=${WARM:-}; [ -n "$warm" ] || warm=$here/../guest/warm/$(sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$root/System/Library/CoreServices/SystemVersion.plist" 2> /dev/null || true)$([ "$what" = recovery ] || echo -host).txt
  [ ! -f "$warm" ] || line file "$warm" /usr/local/uvm/warm 644
  [ -z "${EXTRA:-}" ] || cat "$EXTRA"
}

export KEEP_RE="^com\.github\.uvm\.${KEEP:+|$KEEP}"
keeps() { [ -n "$1" ] && printf '%s\n' "$1" | grep -Eq -- "$KEEP_RE"; }

# CACHE OUT JOB...: launchd's job cache with JOBs in its LaunchDaemons, and without every dictionary, at any depth, whose Label keeps() doesn't take: a
# whole macOS also has some under AppExtensions and SystemLibraryTreeState.
launchd_cache() {
  local in=$1 out=$2 j; shift 2
  for j; do
    printf '\t\t<key>/System/Library/LaunchDaemons/%s</key>\n' "${j##*/}"
    plutil -convert xml1 -o - "$j" | awk '/^<dict>$/, /^<\/dict>$/ {print "\t\t" $0}'
  done > "$out.ours"
  plutil -convert xml1 -o - "$in" | awk -v ours="$out.ours" '
    function bare(i, t) { t = line[i]; sub(/^[ \t]+/, "", t); return t }
    # The line after the value that begins at line I.
    function after(i, t, end, deep) {
      t = bare(i)
      if (match(t, /^<(string|data)>/)) {
        end = "</" substr(t, 2, RLENGTH - 1)
        while (!index(line[i], end) && i < lines) i++
      } else if (t == "<dict>" || t == "<array>")
        for (deep = 1; deep && i < lines; ) {
          t = bare(++i)
          if (t == "<dict>" || t == "<array>") deep++
          else if (t == "</dict>" || t == "</array>") deep--
        }
      return i + 1
    }
    function label(i, t) {
      for (i++; (t = bare(i)) ~ /^<key>/; i = after(i + 1))
        if (t == "<key>Label</key>" && bare(i + 1) ~ /^<string>/) { t = bare(i + 1); sub(/^<string>/, "", t); sub(/<\/string>$/, "", t); return t }
      return ""
    }
    # Copies the value that begins at line I to the result, or sets GONE, and returns the line after it. What is inside of a job stays as it is.
    function value(i, depth, t, end, name, mark) {
      t = bare(i); end = after(i); GONE = 0
      name = t == "<dict>" ? label(i) : ""
      if (t == "<dict>" && (name != "" ? name !~ ENVIRON["KEEP_RE"] : depth == 2 && section ~ />Launch(Daemons|Agents)</)) { GONE = 1; return end }
      if (name != "" || t != "<dict>" && t != "<array>") { while (i < end) kept[++n] = line[i++]; return end }
      kept[++n] = line[i++]
      while (i < end - 1) {
        mark = n; name = ""
        if (bare(i) ~ /^<key>/) { name = bare(i); kept[++n] = line[i++] }
        if (depth == 0) section = name
        i = value(i, depth + 1)
        if (GONE) n = mark
        else if (depth == 0 && name == "<key>LaunchDaemons</key>") {
          if (kept[n] ~ /<dict\/>/) kept[n] = "\t<dict>"; else n--
          while ((getline t < ours) > 0) kept[++n] = t
          kept[++n] = "\t</dict>"
        }
      }
      kept[++n] = line[i]; GONE = 0
      return end
    }
    { line[++lines] = $0 }
    END {
      for (i = 1; i <= lines; i++) if (line[i] == "<dict>") { i = value(i, 0) - 1 } else kept[++n] = line[i]
      for (i = 1; i <= n; i++) print kept[i]
    }' > "$out.xml"
  # Some Label keys hold no name but a dictionary.
  grep -A1 '<key>Label</key>' "$out.xml" | sed -n 's/^.*<string>\(.*\)<\/string>$/\1/p' > "$out.labels"
  if [ "$(grep -c '^com\.github\.uvm\.' "$out.labels")" != $# ] || { [ -z "${KEEP:-}" ] && grep -Eqv -- "$KEEP_RE" "$out.labels"; }; then
    echo "base-spec.sh: $in keeps other jobs: $(grep -Ev -- "$KEEP_RE" "$out.labels" | head -5 | tr '\n' ' ')" >&2; exit 1
  fi
  plutil -convert binary1 -o "$out" "$out.xml"
  rm "$out.ours" "$out.xml" "$out.labels"
  touch -r "$in" "$out"
}

# Apple's launchd stays beside ours, for when a VM needs it (vmm/guest/README.md).
apple_launchd() { file /sbin/launchd | sed 's|/sbin/launchd$|/sbin/launchd.apple|'; }

# Of Apple's jobs only those that KEEP names, ours for the hand-over to launchd (guest/init.c), and what launchd runs at its start for our RAM Data volume.
jobs() {
  local etc=/System/Library/Templates/Data/private/etc work=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/uvm-base.XXXXXX")} d f j ours=()
  mkdir -p "$work"
  for j in ${JOB:-agent net dns}; do ours+=("$here/../recovery/com.github.uvm.$j.plist"); done
  for d in LaunchDaemons LaunchAgents; do
    [ -d "$root/System/Library/$d" ] || continue
    line drop "/System/Library/$d"
    line tree "$root/System/Library/$d" "/System/Library/$d.uvm-disabled" all
    line dir "/System/Library/$d"
    [ -n "${KEEP:-}" ] || continue
    for f in "$root/System/Library/$d"/*; do
      [ -f "$f" ] || continue
      if j=$(plutil -convert xml1 -o - "$f" 2> /dev/null) && ! keeps "$(printf '%s\n' "$j" | awk '/^\t<key>Label<\/key>$/ {getline; sub(/^\t<string>/, ""); sub(/<\/string>$/, ""); print; exit}')"; then
        continue
      fi
      line file "$f" "/System/Library/$d/${f##*/}" 644
      line drop "/System/Library/$d.uvm-disabled/${f##*/}"
    done
  done
  apple_launchd
  line ours
  for f in "${ours[@]}"; do line file "$f" "/System/Library/LaunchDaemons/${f##*/}" 644; done
  if [ -f "$root/System/Library/xpc/launchd.plist" ]; then
    launchd_cache "$root/System/Library/xpc/launchd.plist" "$work/launchd.plist" "${ours[@]}"
    line file "$work/launchd.plist" /System/Library/xpc/launchd.plist 644
  fi
  if [ -d "$root/System/Library/Templates/Data" ]; then
    # Folders that only root may look into are listed without what is in them.
    (cd "$root/System/Library/Templates/Data" && find . -type d ! -path './private/etc*' -print0 2> /dev/null || true) > "$work/folders"
    if [ "$what" != recovery ] && [ -f "$root$etc/passwd" ]; then
      # Only root may read a whole macOS's, and without it no user has a name, so launchd starts nothing that runs as one. All passwords in it are "*", as in passwd.
      awk -F: -v OFS=: '!/^#/ && NF == 7 {print $1, "*", $3, $4, "", 0, 0, $5, $6, $7}' "$root$etc/passwd" > "$work/master.passwd"
      touch -r "$root$etc/passwd" "$work/master.passwd"
      line file "$work/master.passwd" "$etc/master.passwd" 600
      printf './private/var/protected/trustd/private\0' >> "$work/folders"
    fi
    touch -r "$root/System/Library/Templates/Data" "$work/folders"
    line file "$work/folders" /usr/local/uvm/folders 644
  fi
  # What does nothing in place of Apple's; macOS 11.0.1's recovery has no /usr/bin/true.
  local nothing=$root/usr/bin/true
  [ -f "$nothing" ] || { nothing=$work/true; printf '#!/bin/sh\nexit 0\n' > "$nothing"; touch -r "$root/sbin/launchd" "$nothing" 2> /dev/null || touch -t 200101010000 "$nothing"; }
  (cd "$root/" && find System/Library/Filesystems/apfs.fs usr/libexec -name apfs_boot_util 2> /dev/null || true; ls usr/libexec/cc_fips_test usr/sbin/BootCacheControl 2> /dev/null || true) |
    while read -r f; do line file "$nothing" "/$f" 755; done
  # What programs take for recovery's system: launchd then skips the checks and mounts of a Mac's start. The link leads nowhere until it takes over.
  [ -e "$root/System/Library/BaseSystem" ] || [ "$what" = recovery ] || line link /System/Library/BaseSystem /private/var/run/uvm-as-recovery
  line file "$here/../recovery/datavolume.sh" /usr/libexec/rc.temporaryDataVolume.sh 755
  # Recovery has a program under this name that starts the script; a whole macOS has none, and launchd then leaves the folders out.
  [ -e "$root/usr/libexec/rc.temporaryDataVolume" ] || line file "$here/../recovery/datavolume.sh" /usr/libexec/rc.temporaryDataVolume 755
  line file "$here/../recovery/rc.cdrom.sh" /System/Library/Templates/Data/private/etc/rc.cdrom.sh 555
}

line volume uvm
# For a guest that makes the volume writable (uvm-init writable). Recovery's stays below 10 GB, from where on macOS sets a zone apart for often read files.
line room 6144
[ -z "${JOURNAL:-}" ] || line journal
# Folders of the system volume that lead to the Data volume.
links() { [ "$what" = recovery ] || [ ! -f "$root/usr/share/firmlinks" ] || grep '^/usr/\|^/System/' "$root/usr/share/firmlinks"; }
while IFS=$'\t' read -r from to; do line skip "$root$from"; done < <(links)
[ "$what" = recovery ] || line skip "$root/System/Volumes"
if [ "${1:-}" = recovery ]; then
  line tree "$root" / all
  [ -z "$old" ] || line room 1024
  line drop /System/Library/dyld
  if [ -z "$old" ] || [ -d "$root/System/Library/dyld" ]; then line cache "$root/System/Library/dyld" /System/Library/dyld; fi
  line drop /.fseventsd
  if [ -n "$old" ] && [ -z "${KEEP:-}" ]; then apple_launchd; line ours; else jobs; fi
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
# Two Macs with the same macOS agree on this much, also when they have different versions of what follows.
line system
# /sbin/mount_virtiofs is a link to a program in here. "system" already says which macOS it is, so a longer list from here on refuses no image.
[ "$what" = full ] || for d in "$root"/System/Library/Filesystems/*[vV]irt*.fs; do tree "${d#"$root"}"; done

# The folders that the kernel mounts on or looks for, and links to the Data volume, as Apple's recovery system has them.
for d in /System/Volumes/{Data,Preboot,VM,Update,Hardware,xarts,iSCPreboot} /Volumes /.vol /.nofollow /.resolve; do line dir $d; done
line dir /dev 555
while IFS=$'\t' read -r from to; do
  if [ "$from" = /usr/local ]; then line dir /usr/local; else line link "$from" "/System/Volumes/Data/$to"; fi
done < <([ "$what" = small ] || links)
for l in private Users Library Applications opt cores; do line link /$l System/Volumes/Data/$l; done
for l in etc tmp var; do line link /$l private/$l; done

jobs
ours
