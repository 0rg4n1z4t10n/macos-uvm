# The VM's start on this VMM: recovery alone, and everything Xcode needs, three rounds.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; rt=$("$T/runtimedisk.sh"):ro; export MEM=4G LIMIT=40
for r in 1 2 3; do for v in plain all; do
  d=(); [ $v = all ] && { cp -c fresh.dmg work.dmg; d=(xcode/disk.map:ro "$rt" work.dmg); }
  echo "$r $v: $(up $v ${d[@]+"${d[@]}"} 2>&1 | tail -1)"; down
done; done
