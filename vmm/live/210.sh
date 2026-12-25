# UVM_VMM_SECURE=1 with launchd and many of its jobs: why codesign -v on a developer's program waits, and what it waits for.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
sudo rm -rf hfsthree hfslater; mounted withjobs hfslater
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
cat > sign.sh <<'T'
cd /Volumes/tools; export HOME=/private/var/root; TIMEFORMAT='%2R s'
which sample spindump lsof security codesign log
launchctl list | awk '$1 != "-"' | tr '\n' ' '; echo
for c in "codesign -v /bin/ls" "codesign -v ./node" "codesign -dv ./node" "security find-certificate -a -c Apple /System/Library/Keychains/SystemRootCertificates.keychain" "codesign -v ./node"; do
  $c < /dev/null > /private/tmp/o 2>&1 & p=$!; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 0.5; kill -0 $p 2> /dev/null || break; done
  if kill -0 $p 2> /dev/null; then echo "$c: still waiting after 6 s"; sample $p 1 -file /private/tmp/s > /dev/null 2>&1; sed -n '/Call graph/,/Total number/p' /private/tmp/s | grep -v "???" | cut -c1-150 | head -45; kill -9 $p; else wait $p; echo "$c: status $? $(head -c 300 /private/tmp/o | tr '\n' ' ')"; fi
done
launchctl list | awk '$1 != "-"' | tr '\n' ' '; echo; launchctl print system 2> /dev/null | grep -i -E "secur|trust|ocsp|syspolicy" | head -20
T
t=hfs-sign-1; export UVM_VMM_SECURE=1; HFS=hfslater DISKS=tools.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60
sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put sign.sh /private/var/tmp/sign.sh; guest $t 'kill -USR1 1'; sleep 12
sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 100 -- /bin/bash /private/var/tmp/sign.sh 2>&1 | cut -c1-900; down $t
