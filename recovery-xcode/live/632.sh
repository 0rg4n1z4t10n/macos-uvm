# (Again, with the disks counted right; five rounds.) What each addition costs at the start of the VM, in turns: recovery's files, with full macOS's library cache, and everything with its disks.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; rt=$("$T/runtimedisk.sh"):ro; export MEM=4G LIMIT=40
for r in 1 2 3 4 5; do for v in plain cache all; do
  d=(); [ $v = all ] && d=(xcode/disk.map:ro "$rt" work.dmg)
  echo "$r $v: $(up $v ${d[@]+"${d[@]}"} 2>&1 | tail -1)"; down
done; done
