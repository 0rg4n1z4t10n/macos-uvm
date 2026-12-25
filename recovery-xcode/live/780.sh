# The iPhone's one first start in a VM, as its layer would have it: the app built first, then the start as the user runner without 242 services, two minutes to settle, shut down, and the work disk kept as started.dmg.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=6G
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm | grep -E "VM ready|set up" || { savelogs 780; exit 1; }
offlist > off.txt; u true > /dev/null 2>&1; iosoff off.txt > /dev/null
u -t 600 "/tmp/app.sh sim" | grep -E "rc|BUILD"
g -t 1900 "/tmp/firststart.sh"; ctl get /tmp/simboot.txt log/boot780.txt; sed -n '/^boot/,/== phases/p' log/boot780.txt | cut -c1-140
down > /dev/null 2>&1; sleep 2; mv work.dmg started.dmg; ls -l started.dmg
