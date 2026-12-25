#now
# iOS's app database: which files the iPhone from the Mac brought (fresh.dmg), and which the VM made.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 50 'cd /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data; find . -iname "*csstore*" -o -iname "*LaunchServices*" -o -iname "*lsd*" | grep -v "\.app/" | head -30 | while read -r f; do ls -ldT "$f"; done; ls -laT Library/Caches | head -20; tail -2 /tmp/bs.txt; tail -3 /tmp/profile.txt | cut -c1-130'
