#!/bin/bash
# What launchd on demand needs in a disk made by hostbase/hostfs, as EXTRA lines for hostbase/base-spec.sh:
#   jobs.sh ROOT OUT     changed copies of ROOT's files in OUT, which has to stay; the lines go to stdout
# Env as for mkrecovery.sh: JOB (default "agent net dns"), KEEP, DISABLE. Needs root, for the files' owner.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) root=$1; mkdir -p "$2"; out=$(cd "$2" && pwd)
line() { local IFS=$'\t'; printf '%s\n' "$*"; }
rm -rf "$out/root"; mkdir -p "$out/root/System/Library/xpc"
cp -Rp "$root"/System/Library/LaunchDaemons "$root"/System/Library/LaunchAgents "$out/root/System/Library/"
cp -p "$root/System/Library/xpc/launchd.plist" "$out/root/System/Library/xpc/"
args=(); for p in ${DISABLE:-}; do args+=(--disable "$p"); done
[ -n "${KEEP:-}" ] && args+=(--keep "$KEEP")
for j in ${JOB:-agent net dns}; do args+=(--add-plist "$here/com.github.uvm.$j.plist"); done
python3 "$here/launchd-edit.py" "$out/root" "$out/jobs.txt" "${args[@]}"
chown -R 0:0 "$out/root"
(cd "$root/System/Library/Templates/Data" && find . -type d ! -path './private/etc*' -print0) > "$out/folders"
for d in LaunchDaemons LaunchAgents; do
  line drop "/System/Library/$d"
  for s in "" .uvm-disabled; do [ ! -d "$out/root/System/Library/$d$s" ] || line tree "$out/root/System/Library/$d$s" "/System/Library/$d$s"; done
done
line file "$out/root/System/Library/xpc/launchd.plist" /System/Library/xpc/launchd.plist 644
line file "$out/folders" /usr/local/uvm/folders 644
(cd "$root" && find System/Library/Filesystems/apfs.fs usr/libexec -name apfs_boot_util; cd "$root" && ls usr/libexec/cc_fips_test usr/sbin/BootCacheControl 2> /dev/null || true) |
  while read -r f; do line file "$root/usr/bin/true" "/$f" 755; done
line file "$here/datavolume.sh" /usr/libexec/rc.temporaryDataVolume.sh 755
line file "$here/rc.cdrom.sh" /System/Library/Templates/Data/private/etc/rc.cdrom.sh 555
