#now
# How far 728's start is.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 25 'grep -vE "^ *$" /tmp/bs.txt | cut -c1-140 | uniq | tail -3; grep -c Migration /tmp/bs.txt; cut -c1-130 /tmp/profile.txt | tail -24; ls -lT /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data/var/db/lsd | tail -2'
