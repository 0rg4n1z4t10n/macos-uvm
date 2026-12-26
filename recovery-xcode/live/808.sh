# The iPhone's start once more from the Simulator's layer, now without chronod, which draws the widgets: is it calm sooner, and does the UI test still pass?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
export VM=layervm; s=/Volumes/uvmbuild/guest; down > /dev/null 2>&1; . layers/simulator.vm; export MEM CPUS
rm -f chrono.img; cp -c "$WORK" chrono.img; read -r -a disks <<< "$DISKS"; up "$BASE" "${disks[@]}" "$PWD/chrono.img" || exit 1
for _ in $(seq 60); do g -t 180 $s/ready.sh > ready808.txt 2>&1 && break; sleep 0.5; done
g "for p in /uvm/disabled.plist /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled.plist; do sed -i '' 's|</dict>|<key>com.apple.chronod</key><true/></dict>|' \$p; plutil -lint \$p; done"
g -t 900 "$s/user.sh '$s/app.sh sim'" | grep -E "rc|BUILD"
g -t 700 "$s/user.sh 'WAIT=600 $s/simboot.sh'" > log/boot808.txt; grep -E "^boot" log/boot808.txt; sed -n '/where the time/,/== phases/p' log/boot808.txt | cut -c1-140; g -t 700 "$s/settle.sh"
g -t 60 "$s/user.sh '/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl io booted screenshot /uvm/tmp/s.png'" > /dev/null 2>&1; ctl get /uvm/tmp/s.png log/shot808.png
g -t 700 "$s/user.sh '$s/app.sh uitest'"; savelogs 808; down
