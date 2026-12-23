#now
sudo pkill -x ditto; pkill -f cmd-103.sh; pkill -f mkxcode; sleep 1; hdiutil detach -force /tmp/uvm-xcode; rm -f $OUT/xcode.dmg; diskutil list disk0 disk1; ls -la /dev/rdisk0* /dev/rdisk1; tmutil localsnapshot; tmutil listlocalsnapshots /System/Volumes/Data
