#now
# What makes each of iOS's programs so slow to start: time in the kernel or their own; whether they use iOS's library cache; one of them sampled.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 15 'ps axo time,utime,rss,command | sort -r | grep -E "RuntimeRoot|_sim" | head -9 | sed -E "s|/Volumes/ios.*RuntimeRoot/||" | cut -c1-100; ls -laL /Library/Developer/CoreSimulator/Caches/dyld/*/*/ | head; sysctl vm.page_free_count vm.pages 2> /dev/null'
g -t 60 'p=$(pgrep -x mobiletimerd | tail -1); vmmap -summary $p 2>&1 | grep -E "REGION|shared|TEXT|DATA|TOTAL|LINKEDIT|mapped|Physical" | head -14; vmmap $p 2>/dev/null | grep -iE "dyld_sim_shared|sim_shared_cache" | head -4'
u -t 25 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; time $S spawn booted /usr/bin/true; time $S spawn booted /usr/bin/true'
g -t 10 'tail -1 /tmp/profile.txt; time /usr/bin/true'
