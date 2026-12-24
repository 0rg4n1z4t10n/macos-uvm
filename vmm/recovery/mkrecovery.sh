#!/bin/bash
# Make a uvm boot disk from Apple's recoveryOS (BaseSystem, raw): a copy of it
# whose launchd starts our init (init.sh) in place of WindowServer and the
# Recovery app. Apple's files stay as they are; the copy is changed in place.
# Usage: [MODE=session] [EARLY=1] [PID1=1|uvm|uvm-init] [TRIM=1] [JOB=agent] [SSHKEY=FILE.pub] [DISABLE=REGEXES] [KEEP=REGEX] mkrecovery.sh SRC.cdr OUT.cdr FACTS.txt
# PID1=1 puts pid1.sh in launchd's place, PID1=uvm our compiled one (vmm/guest/pid1.c, uvm-init is its child), PID1=uvm-init uvm-init itself. TRIM=1 makes
# Apple's launchd start sooner: its slow boot tasks do nothing or only what we need. JOB=agent
# makes launchd's job the agent instead of init.sh; JOB="agent net dns" also gives it our network
# services, which then run on across a hand-over, for a KEEP without configd and mDNSResponder. KEEP leaves only
# the Apple jobs whose label matches. SSHKEY lets that key's owner log in as root to an sshd started with /usr/local/uvm/sshd_config.
# UNCOMPRESS="PATH..." stores those files or folders unpacked, in a new image of SIZE_MB
# (default 3072, made once by repack.sh): macOS's files are compressed, and unpacking the
# dyld shared cache costs seconds at boot. Storing only the parts that a boot reads unpacked, inside
# the packed file, saves nothing (live script 122). A path that doesn't exist only makes the image larger.
# The library cache then also gets a smaller signature (resign.py), unless RESIGN is empty.
# SNAPROOT=1 makes the guest start from a snapshot of the finished volume, as macOS does from its sealed one:
# without one, dyld looks for replaced libraries at the start of every program after a hand-over to launchd.
# Needs sudo.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$1 out=$2 facts=$3
DISABLE=${DISABLE:-"WindowServer /System/Installation/ LCA\.app Recovery\.app loginwindow Setup.Assistant Installer.Progress Language.Chooser recoveryosd"}
sys=/tmp/uvm-rsys pre=/tmp/uvm-rpre
t0=$SECONDS
lap() { echo "mkrecovery: $1 at $((SECONDS - t0)) s"; }
disk=""
cleanup() { sudo umount "$sys" "$pre" >/dev/null 2>&1 || true; [ -n "$disk" ] && hdiutil detach -force "$disk" >/dev/null 2>&1 || true; }
trap cleanup EXIT
rm -f "$out"
if [ -n "${UNCOMPRESS:-}" ]; then
  big=${src%.cdr}-${SIZE_MB:-3072}m.cdr
  [ -f "$big" ] || { "$here/repack.sh" "$src" "$big.new" "${SIZE_MB:-3072}" && mv "$big.new" "$big"; }
  src=$big
fi
cp -c "$src" "$out" 2>/dev/null || cp "$src" "$out"
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$out" | awk 'NR==1 {print $1}')
vols=$(python3 "$here/volumes.py" "$disk")
echo "$vols"
sysvol=$(echo "$vols" | awk -F'\t' '$2 != "Preboot" && $2 != "Recovery" && $2 != "VM" && $2 != "Update" {print $1; exit}')
prevol=$(echo "$vols" | awk -F'\t' '$2 == "Preboot" {print $1; exit}')
sudo mkdir -p "$sys" "$pre"
sudo mount -t apfs "/dev/$sysvol" "$sys"
for p in ${UNCOMPRESS:-}; do
  [ ! -e "$sys/$p" ] || sudo python3 "$here/unpack.py" "$sys/$p"
done
[[ "${UNCOMPRESS:-}" = *Library/dyld* && "${RESIGN-1}" = 1 ]] && sudo python3 "$here/resign.py" "$sys"/System/Library/dyld/dyld_shared_cache_x86_64{,.01}
[ -n "${UNCOMPRESS:-}" ] && { lap "unpacked $UNCOMPRESS"; df -m "$sys" | tail -1; }
[ -n "$prevol" ] && sudo mount -t apfs -o rdonly "/dev/$prevol" "$pre"
lap "recovery attached"
[ "${INSPECT:-1}" = 1 ] && (
  set +e +o pipefail
  echo "== volumes"; echo "$vols"
  echo "== system volume"; diskutil info "$sysvol" | grep -E "File System|Sealed|Volume Name|Role|Volume Used|Container Total|Container Free"
  df -h "$sys" "$pre"
  echo "== top level"; ls -la "$sys"
  echo "== largest folders"; sudo du -xm -d 3 "$sys" 2>/dev/null | sort -rn | head -40
  echo "== kernel collections (system, then Preboot, which boot.efi reads)"
  ls -la "$sys/System/Library/KernelCollections"; sudo find "$pre" -path "*KernelCollections*" -type f -exec ls -la {} \;
  echo "== dyld"; ls -la "$sys/System/Library/dyld"
  echo "== libraries in the dyld cache (selected)"
  sudo cat "$sys"/System/Library/dyld/dyld_shared_cache_x86_64* 2>/dev/null | grep -a -o -E \
    "/usr/lib/(libicucore|libz|libxml2|libsqlite3|libcurl|libc\+\+)[A-Za-z0-9._]*dylib|/System/Library/Frameworks/(CoreFoundation|Security|Network|SystemConfiguration|CoreServices|Foundation|GSS|Kerberos)\.framework" \
    | sort | uniq -c | head -40
  echo "== tools"; for t in sh bash zsh perl python3 ruby curl tar git xcodebuild clang make ssh rsync; do
    p=""; for dir in bin usr/bin sbin usr/sbin usr/local/bin; do [ -e "$sys/$dir/$t" ] && p=/$dir/$t; done; echo "$t: ${p:-missing}"; done
  echo "== boot plist"; cat "$sys/Library/Preferences/SystemConfiguration/com.apple.Boot.plist"
  sudo find "$pre" -name com.apple.Boot.plist -exec cat {} \;
) > "$facts" 2>&1
lap "recovery inspected"
args=(); for p in $DISABLE; do args+=(--disable "$p"); done
job=(--add com.github.uvm.init=/usr/local/uvm/init.sh)
[ -n "${JOB:-}" ] && { job=(); for j in $JOB; do job+=(--add-plist "$here/com.github.uvm.$j.plist"); done; }
[ -n "${KEEP:-}" ] && args+=(--keep "$KEEP")
sudo python3 "$here/launchd-edit.py" "$sys" /tmp/uvm-jobs.txt "${args[@]}" "${job[@]}"
{ echo "== launchd jobs"; cat /tmp/uvm-jobs.txt; } >> "$facts"
sudo mkdir -p "$sys/usr/local/uvm"
sudo install -m 755 -o root -g wheel "$here/init.sh" "$here/shell.sh" "$here/vsockd.pl" "$sys/usr/local/uvm/"
echo "${MODE:-report}" | sudo tee "$sys/usr/local/uvm/mode" >/dev/null
# EARLY=1: also start init from rc.cdrom.sh, the last of recovery's boot scripts,
# which runs about 16 s before launchd starts its jobs (the launchd job stays as
# a fallback; init runs once).
if [ -n "${EARLY:-}" ]; then
  rc=$sys/System/Library/Templates/Data/private/etc/rc.cdrom.sh
  sudo chmod u+w "$rc"
  printf '\n/usr/local/uvm/init.sh > /dev/console 2>&1 < /dev/null &\n' | sudo tee -a "$rc" >/dev/null
  sudo chmod 555 "$rc"
fi
guest=$here/../guest/build
for f in uvm-init uvm-net uvm-ifname.dylib lookup resident; do [ -f "$guest/$f" ] && sudo install -m 755 -o root -g wheel "$guest/$f" "$sys/usr/local/uvm/"; done
if [ -n "${PID1:-}" ]; then
  [ -e "$sys/sbin/launchd.apple" ] || sudo mv "$sys/sbin/launchd" "$sys/sbin/launchd.apple"
  case $PID1 in uvm) p=$guest/uvm-pid1 ;; uvm-init) p=$guest/uvm-init ;; *) p=$here/pid1.sh ;; esac
  sudo install -m 755 -o root -g wheel "$p" "$sys/sbin/launchd"
fi
if [ -n "${TRIM:-}" ]; then
  sudo find "$sys/System/Library/Filesystems/apfs.fs" "$sys/usr/libexec" -name apfs_boot_util -print -exec cp "$sys/usr/bin/true" {} \;
  for p in usr/libexec/cc_fips_test usr/sbin/BootCacheControl; do [ -e "$sys/$p" ] && sudo cp "$sys/usr/bin/true" "$sys/$p"; done
  rc=$sys/usr/libexec/rc.temporaryDataVolume.sh
  sudo cp "$here/datavolume.sh" "$rc" && sudo chmod 755 "$rc"
  rc=$sys/System/Library/Templates/Data/private/etc/rc.cdrom.sh
  sudo cp "$here/rc.cdrom.sh" "$rc" && sudo chmod 555 "$rc"
fi
if [ -n "${SSHKEY:-}" ]; then
  k=$(mktemp -d); ssh-keygen -q -t ed25519 -N "" -f "$k/ssh_host_ed25519_key"
  sudo install -m 600 -o root -g wheel "$k/ssh_host_ed25519_key" "$here/sshd_config" "$sys/usr/local/uvm/"
  sudo install -m 644 -o root -g wheel "$SSHKEY" "$sys/usr/local/uvm/authorized_keys"
  rm -rf "$k"
fi
if [ -n "${SNAPROOT:-}" ]; then
  sudo bless --folder "$sys/System/Library/CoreServices" --bootefi --create-snapshot
  diskutil apfs listSnapshots "$sysvol"
fi
{ echo "== after"; df -h "$sys"; } >> "$facts"
lap "image changed"
sudo umount "$sys"; [ -n "$prevol" ] && sudo umount "$pre"
hdiutil detach "$disk" >/dev/null 2>&1 || { sync; sleep 1; hdiutil detach -force "$disk" >/dev/null; }; disk=""
lap "image written"
