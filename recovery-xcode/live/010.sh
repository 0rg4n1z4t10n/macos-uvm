#now
pkill -f cmd-4.sh; pkill -f mkxcode.sh; sudo pkill -x rsync; pkill -f "find /tmp/rec"; sleep 3
sudo du -sh /Volumes/uvmdev/Xcode.app 2>/dev/null; diskutil info -plist /Volumes/uvmdev | plutil -extract ParentWholeDisk raw - | xargs hdiutil detach -force; rm -f $OUT/xcode.raw
iostat -w 3 -c 4 disk0; ps axo pid,etime,stat,command | grep " U" | cut -c1-140 | head -20
