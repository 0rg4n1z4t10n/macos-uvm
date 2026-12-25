# Session 1. What recovery holds: its commands and libraries, names only.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
start first || exit 1
uc exec --timeout 30 -- /bin/bash -c 'for d in /bin /sbin /usr/bin /usr/sbin /usr/libexec; do cd $d && for f in *; do [ -f $f ] && [ -x $f ] && echo $d/$f; done; done' > log/commands.txt
uc exec --timeout 30 -- /bin/bash -c 'cat /System/Library/dyld/dyld_shared_cache_x86_64.map; find /System/Library/Frameworks /System/Library/PrivateFrameworks /usr/lib -type f -perm -u+x 2> /dev/null' | grep '^/' | sort -u > log/libraries.txt
wc -l log/commands.txt log/libraries.txt; ls -la base "$W/vmm/guest/warm"
uc exec --timeout 30 -- /bin/bash -c 'id; whoami; mount; df -h; ls -la /usr/local /opt; ls /System/Library/dyld; for m in Socket Fcntl Time::HiRes Digest::SHA; do perl -M$m -e1 2> /dev/null && echo "perl has $m" || echo "perl lacks $m"; done; mount -uw / && mkdir /usr/local/t && rmdir /usr/local/t && echo "the root disk can be written after mount -uw"; mount -ur / && echo "and closed again"'
stop
