# From VM start to the first answer of GitHub's own Node: with the VMM's new default, no code signing checks (free), and with UVM_VMM_SECURE=1 through launchd with amfid, trustd and dirhelper only (secure), three starts each in turns. Then the runner's program with a disk it can write to.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
K='MobileFileIntegrity|trustd|dirhelper'; mounted withjobs hfsthree; [ -s hfslater/image.json ] || { K='amfid|MobileFileIntegrity|trustd|dirhelper'; sudo rm -rf hfslater; mounted withjobs hfslater; cat hfslater/disk.img > /dev/null; }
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
L=$(sed -n '/^printf/p' "$W/vmm/live/206.sh"); eval "$L"
checks() { # NAME: the arguments, and which programs run
  sudo python3 "$B/uvmctl.py" --vsock "vm-$1" put broken /private/var/tmp/broken; guest "$1" 'sysctl -n kern.bootargs vm.cs_enforcement vm.cs_system_enforcement; cd /private/var/tmp; chmod 755 broken; ./broken; echo "broken: $?"; /Volumes/tools/node --version; echo "node: $?"' 2>&1 | tr '\n' ' '; echo; }
cp -c tools.dmg rw.dmg
for r in 1 2 3; do for v in free secure; do t=hfs-node$v-$r; unset UVM_VMM_SECURE; [ $v = free ] || export UVM_VMM_SECURE=1
  HFS=hfsthree DISKS=tools.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60; [ $v = free ] || { [ $r -gt 1 ] || checks $t; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec -- /bin/kill -USR1 1; sleep 0.3; }
  node $t; node $t; [ $r -gt 1 ] || checks $t; down $t
  [ $t = hfs-nodefree-1 ] || continue; t=hfs-runner-1; HFS=hfsthree DISKS=rw.dmg BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60
  guest $t 'cd /Volumes/tools/runner; mount | grep tools; export HOME=/private/var/root; for i in 1 2; do time ./Runner.Listener --version; echo "status $?"; done; for i in 1 2; do time ./Runner.Listener --help | head -5; done' 2>&1 | cut -c1-300 | head -60; down $t
done; done
