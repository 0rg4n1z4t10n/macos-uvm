#!/bin/bash
# Other launchd jobs than the base's (none of Apple's, hostbase/base-spec.sh recovery), as EXTRA lines for base-spec.sh:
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
for d in LaunchDaemons LaunchAgents; do
  line drop "/System/Library/$d"
  line drop "/System/Library/$d.uvm-disabled"
  for s in "" .uvm-disabled; do [ ! -d "$out/root/System/Library/$d$s" ] || line tree "$out/root/System/Library/$d$s" "/System/Library/$d$s"; done
done
line file "$out/root/System/Library/xpc/launchd.plist" /System/Library/xpc/launchd.plist 644
