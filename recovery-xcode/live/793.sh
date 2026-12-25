# All in one VM as a layer and a job would do it: the app built, the certificate's signature, the iPhone's first start in a VM as the user runner without 240 services (profiled), then both tests; its disk is kept as started.dmg.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
[ -s ios/disk.map ] || "$T/mkmap.sh" ios runtime | tail -1 | cut -c1-200; export IOSDISK=ios/disk.map MEM=6G LAZY=1 PROF=$PWD/prof
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; sudo rm -f prof; simvm | grep -E "VM ready|set up" || { savelogs 793; exit 1; }
offlist > off.txt; wc -l < off.txt; u true > /dev/null 2>&1; iosoff off.txt > /dev/null
u -t 900 "/tmp/app.sh sim" 2>&1 | grep -E "rc|BUILD"
u -t 200 "/tmp/sign.sh certificate"
python3 -c 'import time; print(int(time.time() - float(open("vm/t0").read())))' > iphone-at.txt; echo "iPhone's start $(cat iphone-at.txt) s after the VM's"
g -t 1900 'sed -i "" "s|^sleep.*|sleep ${SETTLE:-60}|; /shutdown all/,\$d" /tmp/firststart.sh; /tmp/firststart.sh'; ctl get /tmp/simboot.txt log/boot793.txt; sed -n '/^boot/,/== phases/p' log/boot793.txt | cut -c1-140; ctl get /uvm/tmp/shot.png log/shot793.png
for t in test uitest; do u -t 700 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-793.log"; done; savelogs 793
u -t 100 "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl shutdown all"
g -t 90 'launchctl asuser 501 killall CoreSimulatorService; killall -9 CoreSimulatorService simctl diagnosticd xcodebuild; sleep 3; w=$(cd -P /uvm && pwd); cd /; rm -rf /uvm/tmp/*; sync; umount "$w" || umount -f "$w"; mount | grep -c uvmdev' 2>&1 | tail -2
down > /dev/null 2>&1; sleep 2; mv work.dmg started.dmg; ls -l started.dmg prof
