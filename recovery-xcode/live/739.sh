# A normal user's iPhone without all that no test should need (tools/ios-off.txt and ios-off-more.txt, some 245 of 360 services): its start, the app built, both tests, the certificate's signature.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=7G
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm > /dev/null || { savelogs 739; exit 1; }
u "true"; l=$(cat "$T/ios-off.txt" "$T/ios-off-more.txt" | grep -E -f - log/ios-jobs.txt | grep -vE 'testmanager|instruments|UIKitApplication'); wc -l <<< "$l"
g "for d in /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*; do t=/private/var/tmp/com.apple.CoreSimulator.SimDevice.\${d##*/}; mkdir -p \$t; f=\$t/disabled.plist; { echo '<plist version=\"1.0\"><dict>'; for s in $(tr '\n' ' ' <<< "$l"); do echo \"<key>\$s</key><true/>\"; done; echo '</dict></plist>'; } > \$f; plutil -lint \$f; chown -R 501:20 \$t; done"
u -t 900 "WAIT=700 /tmp/simboot.sh" > log/boot739.txt
grep -E "^boot|where the time" -A34 log/boot739.txt | grep -v "^PNG\|Detected" | cut -c1-150; ctl get /uvm/tmp/shot.png log/shot739.png
u -t 900 "/tmp/app.sh sim"; for t in test uitest; do u -t 600 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-739.log"; done; savelogs 739
u -t 200 "/tmp/sign.sh certificate"
