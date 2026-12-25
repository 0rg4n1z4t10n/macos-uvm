#now
# Does the iPhone's disk made on the Mac hold iOS's app database? And the Mac's own copy of that iPhone?
cd "$OUT" || exit; m=$(mktemp -d); d=$(hdiutil attach -readonly -nobrowse -mountpoint "$m" fresh.dmg | awk 'NR==1 {print $1}')
sudo find "$m/root" -path "*db/lsd*" -exec ls -ldT {} +; hdiutil detach "$d" > /dev/null
sudo find ~/Library/Developer/CoreSimulator/Devices -path "*db/lsd*" -exec ls -ldT {} +
sudo find ~/Library/Developer/CoreSimulator/Devices -name "*.csstore" -exec ls -ldT {} +; sudo find /private/var/folders -name "*LaunchServices*csstore*" 2> /dev/null | head
