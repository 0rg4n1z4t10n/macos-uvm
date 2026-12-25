# From started.dmg, whose iPhone started once in a VM: the start, both tests, the certificate's signature.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=6G
down > /dev/null 2>&1; [ -s started.dmg ] || exit 1; cp -c started.dmg work.dmg; simvm | grep -E "VM ready|set up" || { savelogs 784; exit 1; }
u true > /dev/null 2>&1; iosoff off.txt > /dev/null
u -t 1000 "WAIT=900 /tmp/simboot.sh" > log/boot784.txt; sed -n '/^boot/,/== phases/p' log/boot784.txt | cut -c1-140; sed -n '/== phases/,/== proc/p' log/boot784.txt | tail -5; ctl get /uvm/tmp/shot.png log/shot784.png
for t in test uitest; do u -t 900 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-784.log"; done; savelogs 784
u -t 200 "/tmp/sign.sh certificate"
