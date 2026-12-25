# The Simulator as a normal user, as on a Mac: iOS's files as a map, the iPhone from the Mac, whose app database has the name a user's Simulator looks for. The start, both tests; then once more in a new VM. 7 GB in place of 9, as the Mac has 14 for itself, the VM and its file cache.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; "$T/runtimedisk.sh" > /dev/null; [ -s ios/disk.map ] || "$T/mkmap.sh" ios runtime 2>&1 | tail -2 | cut -c1-250; export IOSDISK=ios/disk.map MEM=7G
start() {
  down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm > setup.txt 2>&1 || { tail -20 setup.txt; savelogs 744; return 1; }; grep -E "ready|set up" setup.txt
  g 'rm -f /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled*.plist'; u "id; echo \$HOME; ls -ld /uvm/root ~/Library/Developer/" || return
  u -t 900 "WAIT=600 /tmp/simboot.sh" > "log/boot744-$1.txt"
  echo "== $1: $(grep -E '^boot' "log/boot744-$1.txt" | tr '\n' ' ')"; sed -n '/where the time/,/== phases/p' "log/boot744-$1.txt" | cut -c1-140 | head -40
}
if ! start map; then unset IOSDISK; start raw || exit 1; fi
ctl get /uvm/tmp/shot.png log/shot744.png; g -t 10 'ls -l /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data/var/db/lsd'
u -t 900 "/tmp/app.sh sim"; for t in test uitest; do u -t 600 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-744.log"; done; savelogs 744
start again
