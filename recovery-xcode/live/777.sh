# 771 again with iOS at the Mac's path (setup.sh), so that lsd finds its app database right: the app built first, as a job would, then the start, both tests, the certificate's signature.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=6G
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm | grep -E "VM ready|set up" || { savelogs 777; exit 1; }
offlist > off.txt; wc -l < off.txt; u true > /dev/null 2>&1; iosoff off.txt > /dev/null
u -t 600 "/tmp/app.sh sim"
u -t 1000 "WAIT=900 /tmp/simboot.sh" > log/boot777.txt; sed -n '/^boot/,/== phases/p' log/boot777.txt | cut -c1-140; sed -n '/== phases/,/== proc/p' log/boot777.txt | tail -5; ctl get /uvm/tmp/shot.png log/shot777.png
for t in test uitest; do u -t 900 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-777.log"; done; savelogs 777
u -t 200 "/tmp/sign.sh certificate"
