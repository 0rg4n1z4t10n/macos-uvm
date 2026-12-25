#!/bin/bash
# services.sh: under launchd, starts the Apple services listed in the layer's jobs file (one label suffix
# per line, such as trustd) that the image keeps switched off. The image's own jobs are already there.
here=$(cd "$(dirname "$0")" && pwd)
t0=$(date +%s)
loaded() { launchctl print "system/com.apple.$1" > /dev/null 2>&1; }
rc=0
while read -r j; do
  [ -n "$j" ] || continue
  if ! loaded "$j"; then
    for d in /System/Library/LaunchDaemons.uvm-disabled /System/Library/LaunchDaemons; do
      [ -f "$d/com.apple.$j.plist" ] && launchctl bootstrap system "$d/com.apple.$j.plist" 2> /dev/null && break
    done
  fi
  loaded "$j" && echo "services: $j ready" || { echo "services: $j missing"; rc=1; }
done < <(cat "$here/jobs" 2> /dev/null)
echo "services: done in $(( $(date +%s) - t0 )) s"
exit $rc
