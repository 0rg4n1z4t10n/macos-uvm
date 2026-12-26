# Is the start with everything slower on this VMM because its disk is now over 10 GB (6 GB of room for a writable system)? The same disk with 1 GB of room, in turns.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; rt=$("$T/runtimedisk.sh"):ro; export MEM=4G LIMIT=40
sed "s/^room	6144/room	1024/" all/spec > small.lines; mkdir -p small.new; cp small.lines small.new/spec; grep -n "^room" small.new/spec
(. "$T/spec.sh"; finish_map small); grep -o '"disk": [0-9]*' small/disk.json
for r in 1 2 3; do for v in all small; do
  cp -c fresh.dmg work.dmg; echo "$r $v: $(up $v xcode/disk.map:ro "$rt" work.dmg 2>&1 | tail -1)"; down
done; done
