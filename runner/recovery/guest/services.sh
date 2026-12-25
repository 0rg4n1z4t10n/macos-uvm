#!/bin/bash
# services.sh: start the Apple services listed in the layer's jobs file (one label suffix per line,
# such as trustd; none: launchd stays off). On the base, process 1 is ours: it hands over to Apple's launchd on SIGUSR1, with
# the jobs the image keeps; a listed job the image keeps switched off is added with launchctl.
here=$(cd "$(dirname "$0")" && pwd)
t0=$(date +%s)
grep -q . "$here/jobs" 2> /dev/null || { echo "services: none listed"; exit 0; }
loaded() { launchctl print "system/com.apple.$1" > /dev/null 2>&1; }
if ! launchctl print system > /dev/null 2>&1; then
  echo "services: handing process 1 over to launchd"
  kill -USR1 1
  for _ in $(seq 150); do launchctl print system > /dev/null 2>&1 && break; sleep 0.2; done
fi
rc=0
while read -r j; do
  [ -n "$j" ] || continue
  if ! loaded "$j"; then
    for d in /System/Library/LaunchDaemons.uvm-disabled /System/Library/LaunchDaemons; do
      [ -f "$d/com.apple.$j.plist" ] && launchctl bootstrap system "$d/com.apple.$j.plist" 2> /dev/null && break
    done
  fi
  loaded "$j" && echo "services: $j ready" || { echo "services: $j missing"; rc=1; }
done < "$here/jobs"
echo "services: done in $(( $(date +%s) - t0 )) s"
exit $rc
