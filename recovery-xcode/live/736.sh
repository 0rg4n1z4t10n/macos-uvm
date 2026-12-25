#now
# How far 735's start is, a normal user's.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 25 'grep -vE "^ *$" /tmp/bs.txt | cut -c1-140 | uniq | tail -4; cut -c1-150 /tmp/profile.txt | tail -20; ls -lT /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data/var/db/lsd | tail -4; ps axo user,command | grep -E "[C]oreSimulatorService|[l]aunchd_sim" | cut -c1-120'
