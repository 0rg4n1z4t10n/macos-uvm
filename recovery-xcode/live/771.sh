# The iPhone of a normal user without the services that nothing asks for (dmd, geod and navd are back: their clients called them 270 times a second, 769), 4 processors, 6 GB, timers that stay set: the start, the app built, both tests, the certificate's signature.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=6G
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm | grep -E "VM ready|set up" || { savelogs 771; exit 1; }
offlist > off.txt; wc -l < off.txt; u true > /dev/null 2>&1; iosoff off.txt > /dev/null
u -t 1000 "WAIT=900 /tmp/simboot.sh" > log/boot771.txt; sed -n '/^boot/,/== phases/p' log/boot771.txt | cut -c1-140; sed -n '/== phases/,/== proc/p' log/boot771.txt | tail -5; ctl get /uvm/tmp/shot.png log/shot771.png
u -t 900 "/tmp/app.sh sim"; for t in test uitest; do u -t 900 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-771.log"; done; savelogs 771
u -t 200 "/tmp/sign.sh certificate"
