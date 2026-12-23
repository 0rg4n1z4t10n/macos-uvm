#now
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools
while ! grep -q "image written\|^\[exit" log/005.log; do sleep 3; done
MEM=4096 LIFE=900 $T/vm.sh start plain "$OUT/root-plain.raw"; $T/vm.sh wait plain 200
python3 "$VMM/ci/milestones.py" vm/plain.serial
ip=$($T/vm.sh ip plain); echo "ip $ip"; cat /var/db/dhcpd_leases
g() { python3 $T/guest.py -t 40 "$ip" "$@"; }
[ -n "$ip" ] && [ "$ip" != none ] && { g 'sw_vers; sysctl hw.optional.avx2_0 hw.ncpu hw.memsize; mount; df -h; id; ls -la /uvm /Library /var/root/Library; csrutil status; launchctl print user/0 | head -40; ps axo pid,rss,command'; }
