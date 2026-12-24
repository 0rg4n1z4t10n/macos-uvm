#!/bin/bash
# In the VM: which launchd services have run, with processor time: "runs pid cpu label", most time first.
for d in system "user/0" ${EXTRA_DOMAINS:-}; do
  launchctl print $d 2> /dev/null | sed -n '/^\tservices = {/,/^\t}/p' | awk 'NF == 3 {print $3}' | while read -r l; do
    i=$(launchctl print "$d/$l" 2> /dev/null)
    runs=$(sed -n 's/^\truns = //p' <<< "$i" | head -1); pid=$(sed -n 's/^\tpid = //p' <<< "$i" | head -1)
    [ "${runs:-0}" = 0 ] && [ -z "$pid" ] && continue
    cpu=$([ -n "$pid" ] && ps -o time= -p "$pid" | tr -d ' ')
    printf '%4s %6s %10s %s %s\n' "${runs:-?}" "${pid:--}" "${cpu:--}" "$d" "$l"
  done
done | sort -k3 -r
