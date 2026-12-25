# The VMM and the base; what recovery holds: its commands and libraries (names only), and which of the libraries that the tools need are there.
. "$GITHUB_WORKSPACE/layers/mac/lib.sh"
build || exit 1
cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
sudo mdutil -a -i off > /dev/null 2>&1
"$B/mkbase.sh" base > mkbase.log 2>&1 || { tail -30 mkbase.log; exit 1; }
tail -2 mkbase.log | cut -c1-200
disk uvmwork 8192 || exit 1
start first || exit 1
uc exec --timeout 30 -- /bin/bash -c 'for d in /bin /sbin /usr/bin /usr/sbin /usr/libexec; do cd $d && for f in *; do [ -f $f ] && [ -x $f ] && echo $d/$f; done; done' > log/commands.txt
uc exec --timeout 30 -- /bin/bash -c 'cat /System/Library/dyld/dyld_shared_cache_x86_64.map 2> /dev/null' | grep '^/' | sort -u > log/libraries.txt
wc -l log/commands.txt log/libraries.txt
uc exec --timeout 30 -- /bin/bash -c 'id; whoami; ls -la /usr/local /opt / | head -60; mount; df -h; ls /usr/share/locale | head; ls /System/Library/Perl/5.34 | head -40; perl -MSocket -e1; perl -MTime::HiRes -e1'
uc exec --timeout 30 -- /bin/bash -c 'mount -uw / && mkdir /usr/local/t && rmdir /usr/local/t && echo "root disk can be written after mount -uw"; mount -ur / && echo "and closed again"'
stop
