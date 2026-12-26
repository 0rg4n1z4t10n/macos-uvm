# Sourced by mkmap.sh and layers/host.sh: what goes on Xcode's disks and into the base, as lines for vmm/hostbase's hostfs.
# Everything is taken from the Mac this runs on. HOST_ROOT: another root in place of the Mac's, for checklayers.sh.
# IOS_ID and IOS_BUILD name the iOS runtime.
T=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) H=${HOST_ROOT:-}
IOS_ID=${IOS_ID:-iOS-18-5} IOS_BUILD=${IOS_BUILD:-22F77}
line() { local IFS=$'\t'; printf '%s\n' "$*"; }
each() { # HOST_FOLDER GUEST_FOLDER SKIP_REGEX: the folder's entries but those that match
  local p
  for p in "$1"/*; do
    [[ ${p##*/} =~ ^($3)$ ]] && continue
    if [ -L "$p" ]; then line link "$2/${p##*/}" "$(readlink "$p")"
    elif [ -d "$p" ]; then line tree "$p" "$2/${p##*/}" all
    else line file "$p" "$2/${p##*/}"; fi
  done
}
# Compilers, tools and SDKs: enough on plain Recovery.
xcode_files() {
  local x p; x=$(readlink -f "${XCODE:-$H/Applications/Xcode.app}")
  line file "$T/../uvm-layer.json" /uvm-layer.json 644
  line file "$T/../guest/withsdk.sh" /bin/withsdk 755
  each "$x/Contents" /Xcode.app/Contents 'Applications|Developer'
  # xctrace needs its libraries
  [ ! -d "$x/Contents/Applications/Instruments.app" ] || line tree "$x/Contents/Applications/Instruments.app" /Xcode.app/Contents/Applications/Instruments.app all
  each "$x/Contents/Developer" /Xcode.app/Contents/Developer 'Documentation|Platforms'
  for p in iPhoneOS iPhoneSimulator MacOSX; do line tree "$x/Contents/Developer/Platforms/$p.platform" "/Xcode.app/Contents/Developer/Platforms/$p.platform" all; done
}
# What xcodebuild wants under /Library: CoreSimulator, the device types, receipts and the accepted licence.
support_files() {
  local p
  line tree "$H/Library/Developer/PrivateFrameworks" /add/Developer/PrivateFrameworks all
  line tree "$H/Library/Developer/CoreSimulator/Profiles/DeviceTypes" /add/Developer/CoreSimulator/Profiles/DeviceTypes all
  for p in "$H"/Library/Apple/System/Library/Receipts/com.apple.pkg.{MobileDevice,CoreTypes,XcodeSystemResources}*; do line file "$p" "/add/Receipts/${p##*/}"; done
  for p in "$H"/var/db/receipts/com.apple.pkg.*; do [[ $p =~ MobileDevice|CoreTypes|Xcode ]] && line file "$p" "/add/receipts-db/${p##*/}"; done
  line file "$H/Library/Preferences/com.apple.dt.Xcode.plist" /add/com.apple.dt.Xcode.plist 644
}
# iOS's library cache, which CoreSimulator makes for each build of macOS at a runtime's first start.
ios_cache_folder() { compgen -G "$H/Library/Developer/CoreSimulator/Caches/dyld/$(sw_vers -buildVersion)/*$IOS_ID.$IOS_BUILD" | head -1 || true; }
ios_cache() {
  local p; p=$(ios_cache_folder); [ -n "$p" ] || return 0
  line tree "$p" "/caches/dyld/$(basename "$(dirname "$p")")/com.apple.CoreSimulator.SimRuntime.$IOS_ID.$IOS_BUILD" all
}
# The iOS runtime's files from where macOS has them mounted.
runtime_files() { line tree "$(mount | awk -v at="/iOS_$IOS_BUILD\$" '$3 ~ at {print $3; exit}')" / all; line drop /.fseventsd; }
guest_scripts() { local p; for p in "${2:-$T/../guest}"/* "$VMM"/recovery/services/accounts/uvm-adduser*; do [ ! -f "$p" ] || line file "$p" "$1/${p##*/}" 755; done; }
# base_extra NAME PART...: changes to recovery's system, mounted at ROOT; mkmap.sh says what the parts are. NAME (a full
# path) begins the names of files that the lines refer to, so they have to stay.
base_extra() {
  local name=$1 what p d; shift
  line link /uvm "Volumes/${WORK:-uvmdev}"
  for what in "$@"; do case $what in
    cache)
      d=${CACHE_DIR:-$H/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld}; [ -d "$d" ] || [ -n "${CACHE_DIR:-}" ] || d=$H/System/Library/dyld
      # The kernel only takes a library cache whose files are root's; slimcache.py's are the user's.
      line drop /System/Library/dyld; line owner root; line cache "$d" /System/Library/dyld; line owner kept
      line drop /System/Library/dyld/aot_shared_cache; line file "$H/usr/lib/dyld" /usr/lib/dyld ;;
    jobs)
      sudo env DISABLE="WindowServer /System/Installation/ LCA\.app Recovery\.app RecoveryOS.Agent loginwindow Setup.Assistant Installer.Progress Language.Chooser recoveryosd $(tr '\n' ' ' < "$T/drop.txt")$(case ${JOB:-} in *dns*) echo mDNSResponder ;; esac)" \
        KEEP="${KEEP:-}" JOB="${JOB:-agent}" "$VMM/recovery/jobs.sh" "$ROOT" "$name.jobs"
      [ -z "${DEMAND:-}" ] || sudo python3 "$T/demand.py" "$name.jobs/root" >&2 ;;
    added)
      while IFS= read -r p; do
        # /Library is in memory in the VM, so what macOS keeps in /Library/Apple goes to /System/Library (setup.sh links it)
        [ -e "$H$p" ] || { echo "not on this Mac: $p" >&2; continue; }
        d=${p#/Library/Apple}
        if [ -d "$H$p" ]; then line tree "$H$p" "$d" all; else line file "$H$p" "$d"; fi
      done < "$T/../added.txt"
      grep '^/Library/Apple/' "$T/../added.txt" > "$name.links"; line file "$name.links" /usr/local/uvm/xcode-links 644
      line link /Applications/Xcode.app /uvm/Xcode.app ;;
    files) base_extra "$name" added | tail -n +2; 
      # a copy, as a map's files must not change while a VM uses it
      rm -rf "$name.guest"; cp -R "$T/../guest" "$name.guest"; guest_scripts /usr/local/uvm "$name.guest" ;;
    *) echo "$what?" >&2; return 64 ;;
  esac; done
}
# Of base_extra's lines, those for /System/Library, as seen from that folder, or (split_syslib rest) the others.
split_syslib() {
  awk -F'\t' -v OFS='\t' -v rest="${1:-}" '$1 == "owner" {print; next} {d = ($1 ~ /^(tree|file|cache)$/) ? 3 : 2; there = index($d "/", "/System/Library/") == 1}
    rest != "" && !there {print} rest == "" && there {$d = substr($d, 16); print}'
}
# finish_map NAME: NAME.new/spec made into NAME/disk.map, with recovery's kernel beside it
finish_map() {
  sudo env CACHE_HASHES="${CACHE_HASHES:-all}" "${HOSTFS:-$VMM/hostbase/build/hostfs}" map "$1.new/spec" "$1.new/disk.map" > "$1.new/disk.json"
  sudo chown "$(id -u)" "$1.new/disk.map"
  sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' "$1.new/disk.json" > "$1.new/boot-uuid"
  ln boot.kc "$1.new/boot.kc" 2> /dev/null || cp boot.kc "$1.new/boot.kc"
  rm -rf "$1"; mv "$1.new" "$1"
}
