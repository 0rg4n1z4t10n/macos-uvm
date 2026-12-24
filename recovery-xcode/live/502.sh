# First starts from maps: recovery's own files, then with full macOS's library cache and launchd on demand.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
for v in plain all; do
  echo "== $v"; up $v || { tail -5 vm/vmm.err; continue; }
  g 'sw_vers -productVersion; mount | head -3; ls /System/Library/dyld | head; cat /var/run/uvm-init.txt | tr "\n" " "'
  [ $v = all ] && { tolaunchd; g "/usr/local/uvm/census.sh; ps axo pid,time,rss,command | cut -c1-120 | head -40"; }
  savelogs 502-$v; down
done
