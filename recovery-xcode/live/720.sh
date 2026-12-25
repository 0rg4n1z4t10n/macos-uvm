#now
# Which disk gives input/output errors.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 20 'grep "I/O error" /var/log/system.log | sed "s/.*: disk/disk/" | sort | uniq -c; mount | grep "^/dev/disk"; grep "I/O error" /var/log/system.log | sed -n "1p;\$p"; for d in /dev/disk?; do echo "$d $(ls -l /dev/r${d#/dev/} | cut -c1-10)"; done; tail -2 /tmp/bs.txt; ps axo %cpu,time,command | sort -rn | head -6 | cut -c1-140'
