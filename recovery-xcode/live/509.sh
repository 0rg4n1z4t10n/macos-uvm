# What each addition costs at the start of the VM, in turns: recovery's files, with full macOS's library cache, and everything with its disks.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; rt=$("$T/runtimedisk.sh"); export MEM=4G LIMIT=40
for r in 1 2 3; do for v in plain cache all; do
  d=(); [ $v = all ] && d=(xcode/disk.map "$rt,ro" work.dmg)
  echo "$r $v: $(up $v ${d[@]+"${d[@]}"} 2>&1 | tail -1)"; down
done; done
MEM=9G up all xcode/disk.map "$rt,ro" work.dmg; tolaunchd; time g -t 120 /usr/local/uvm/setup.sh > /dev/null; down; du -sm all.jobs
