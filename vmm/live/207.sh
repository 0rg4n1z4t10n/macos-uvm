# As live 206 with the new defaults: nothing set (now) against one signature and the kernel's check left alone (code), four starts each in turns; eight commands after each switch, and an image with one signature under the VMM's default (mixed), once.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
sudo rm -rf hfs*; CACHE_HASHES=code mounted withjobs hfsall; mounted withjobs hfslater; cat hfs{later,all}/disk.img > /dev/null
printf '#include <stdio.h>\nint main(void) { puts("whole program"); return 0; }\n' > p.c; cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o whole p.c && codesign -f -s - -o kill,hard,runtime whole; python3 -c 'd = open("whole", "rb").read(); assert d.count(b"whole program") == 1; open("broken", "wb").write(d.replace(b"whole program", b"amend program"))'; chmod 755 broken; codesign -v broken; ./broken; echo "on the host: $?"
after() {
  grep -h "library cache" "vm-$1/vmm.err"
  for f in whole broken; do sudo python3 "$B/uvmctl.py" --vsock "vm-$1" put $f /private/var/tmp/$f; done; guest "$1" 'echo "check $(sysctl -n vm.cs_system_enforcement)"; cd /private/var/tmp; chmod 755 whole broken; ./whole; echo "whole: $?"; ./broken; echo "broken: $?"; cat /var/run/uvm-signed' 2>&1 | tr '\n' ' '; echo
  guest "$1" 'perl -e "while (1) { socketpair(A, B, 1, 1, 0); close A; close B; }" > /dev/null 2>&1 & sleep 0.3; kill -USR1 1'; sleep 5; local i st bad=0
  for i in 1 2 3 4 5 6 7 8; do guest "$1" 'echo after the switch' > one.txt 2>&1; st=$?; [ $st = 0 ] || { bad=$((bad + 1)); echo "$1 command $i: status $st $(cat one.txt)"; }; done; echo "$1: $bad of 8 failed"
  [ $bad = 0 ] || { sudo python3 "$B/uvmctl.py" --vsock "vm-$1" get /private/var/log/uvm-agent.log agent.log; sudo cat agent.log | tail -12; tail -5 "vm-$1/serial.log"; tail -5 "vm-$1/vmm.err"; }
}
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; unset UVM_VMM_CACHE_LATER; case $v in apple) HFS=hfsnet;; now) HFS=hfslater;; code) export UVM_VMM_CACHE_LATER=0;; mixed) ;; esac
    BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
turns "271 272 273 274" "now code" after; turns "271" "mixed" after
python3 "$H/ci/marks.py" <(grep -E -- "-27[1-4] " log/rows.txt) code now; python3 "$H/ci/hostspeed.py" <(grep -E -- "-27[1-4] " log/rows.txt) log code now
