# iOS's files as a map, read through the Mac's file cache, in place of its raw disk: two iPhone starts from 723's disk, each in a new VM, the second with the cache filled by the first.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; "$T/runtimedisk.sh" > /dev/null; "$T/mkmap.sh" ios runtime 2>&1 | tail -2 | cut -c1-250; export IOSDISK=ios/disk.map
for r in 1 2; do
  down > /dev/null 2>&1; cp -c warm.dmg work.dmg; simvm > /dev/null || { savelogs 734; exit 1; }
  g -t 900 "WAIT=700 /usr/local/uvm/simboot.sh" > "log/boot734-$r.txt"
  echo "== $r: $(grep -E '^boot' "log/boot734-$r.txt" | tr '\n' ' ')"; sed -n '/where the time/,/== phases/p' "log/boot734-$r.txt" | cut -c1-140 | head -30
done
