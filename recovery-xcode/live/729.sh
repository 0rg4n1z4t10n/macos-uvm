#now
# How far the second start is, and the state of the app database.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 25 'tail -2 /tmp/bs.txt; cut -c1-130 /tmp/profile.txt | tail -20; ls -lT /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data/var/db/lsd; mount | grep Volumes; grep -c "I/O error" /var/log/system.log; uptime'
