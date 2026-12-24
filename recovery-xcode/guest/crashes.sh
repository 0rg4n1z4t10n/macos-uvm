#!/bin/bash
# In the VM: what the crash reporter has been working on.
find /Library/Logs /var/root/Library/Logs /uvm/root /private/var/mobile /private/var/db/diagnostics -name '*.ips' -o -name '*.crash' -o -name '*.spin' 2> /dev/null > /tmp/crashes
wc -l < /tmp/crashes
while read -r f; do
  /usr/bin/perl -ne 'print "$1 " if !$n && /"(?:app_name|name)"\s*:\s*"([^"]*)"/ && ++$n; print "[$1] " if /"(?:signal|type|indicator)"\s*:\s*"([^"]*)"/' "$f" 2> /dev/null; echo "${f##*/}"
done < /tmp/crashes | sort | uniq -c | sort -rn | cut -c1-220 | head -30
while read -r f; do cp "$f" /uvm/tmp/last.ips; break; done < <(xargs ls -t < /tmp/crashes 2> /dev/null)
head -c 1500 /uvm/tmp/last.ips 2> /dev/null
