# The code signing tools with a small set of launchd's jobs and our own network and name service in place of configd and mDNSResponder: how long they take, and which jobs they need.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd|syspolicyd|ocspd|trustdFileHelper|taskgated|nsurlsessiond|networkd|systemkeychain|keybagd|usermanagerd|cryptexd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
K='MobileFileIntegrity|com.apple.trustd|dirhelper|com.apple.securityd|systemkeychain|cfprefsd|opendirectoryd|authd|notifyd'; mounted withjobs hfssign
none() { :; }
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfslater a=""; unset UVM_VMM_CACHE_LATER; case $v in apple) HFS=hfsnet;; now) ;; cs) a=" $CS";; amfi) a=" $AMFI";; off) a=" $CS $AMFI";; esac
    BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
CS=cs_enforcement_disable=1 AMFI=amfi_get_out_of_my_way=1
R=$(ls -d ~/actions-runner/cached ~/actions-runner 2> /dev/null | while read -r d; do [ -x "$d/bin/Runner.Listener" ] && echo "$d" && break; done); N=$(ls -d "$R"/externals/node2*/bin/node | tail -1); G=/Library/Developer/CommandLineTools/usr; ls -d "$R" "$N" "$G/bin/git"
if [ ! -f tools.dmg ]; then
  mkdir -p tools/git/bin tools/git/libexec tools/git/share; cp -RL "$R/bin" tools/runner; cp "$N" tools/node; cp -R $G/bin/git tools/git/bin/; cp -R $G/libexec/git-core tools/git/libexec/; cp -R $G/share/git-core tools/git/share/; du -sh tools
  for f in tools/node tools/runner/Runner.Listener tools/git/bin/git; do codesign -dv "$f" 2>&1 | grep -E "^(Identifier|CodeDirectory|TeamIdentifier)" | tr '\n' ' '; echo; done
  hdiutil create -quiet -srcfolder tools -fs HFS+ -volname tools -layout GPTSPUD -format UDRW tools.dmg
fi
node() { # NAME: until node has answered over a new connection, from VM start
  local t=$1 i; for i in $(seq 60); do if sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 20 -- /Volumes/tools/node --version > one.txt 2>&1; then break; fi; sleep 0.1; done
  python3 -c "import time; print('NODE $t %.2f s after VM start, try $i:' % (time.time() - float(open('vm-$t/t0').read())), open('one.txt').read().strip()[:80])" | tee -a log/node.txt; }
printf '#include <stdio.h>\nint main(void) { puts("whole program"); return 0; }\n' > p.c; cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o p p.c; cp /usr/bin/sample sample-host
printf '#include <stdio.h>\nint main(void) { puts("whole program"); return 0; }\n' > p.c; cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o p p.c
cat > sign.sh <<'T'
cd /private/var/tmp; export HOME=/private/var/root; N=/Volumes/tools/node; TIMEFORMAT='%2R s'
try() { local t; t=$( { time perl -e 'alarm 50; exec @ARGV' "$@" < /dev/null > /private/tmp/o 2>&1; echo "status $?"; } 2>&1 | tr '\n' ' '); echo "$*: $t$(tail -c 160 /private/tmp/o | tr '\n' ' ')"; }
jobs() { launchctl list | awk 'NR > 1 {print $1 ":" $3}' | tr '\n' ' '; echo; }
jobs; try curl -sS -m 5 -o /dev/null -w '%{http_code}' http://ocsp.apple.com/
cp p q; try codesign -f -s - q; try codesign -v q; try codesign -v /bin/ls; try codesign -v $N; try codesign -v $N; try security find-identity
p=$(launchctl list | awk '$3 == "com.apple.trustd" {print $1}'); codesign -v $N & sleep 1; sample $p 1 -file /private/tmp/s > /dev/null 2>&1; wait; sed -n '/Call graph/,/Total number/p' /private/tmp/s | grep -E "DispatchQueue|ocsp|OCSP|URLSession|Trust|nw_|_block_invoke" | sed -E 's/ \[0x[^]]*\]//; s/^    //' | cut -c1-170 | head -40; jobs
for j in com.apple.securityd com.apple.systemkeychain com.apple.cfprefsd.xpc.daemon com.apple.opendirectoryd com.apple.authd com.apple.notifyd com.apple.bsd.dirhelper; do launchctl bootout system/$j 2>&1 | head -1; echo "without $j too"; launchctl kickstart -k system/com.apple.trustd; try codesign -v $N; try codesign -f -s - q; try codesign -v q; done; jobs
T
t=hfs-signsmall-1; HFS=hfssign DISKS=tools.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60; for f in sign.sh p; do sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put $f /private/var/tmp/$f; done; guest $t 'chmod 755 /private/var/tmp/p; kill -USR1 1'; sleep 6
sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 240 -- /bin/bash /private/var/tmp/sign.sh 2>&1 | cut -c1-600; down $t
