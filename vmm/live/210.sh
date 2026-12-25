# Apple's code signing tools with launchd and many of its jobs: which work, what a waiting one waits for, and which jobs they need, with UVM_VMM_SECURE=1 and without.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd|syspolicyd|ocspd|trustdFileHelper|taskgated|nsurlsessiond|networkd|systemkeychain|keybagd|usermanagerd|cryptexd'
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
printf '#include <stdio.h>\nint main(void) { puts("whole program"); return 0; }\n' > p.c; cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o p p.c; cp /usr/bin/sample sample-host
cat > sign.sh <<'T'
cd /private/var/tmp; export HOME=/private/var/root; N=/Volumes/tools/node; S=$(command -v sample || echo /private/var/tmp/sample-host)
look() { echo "  -- $(ps -o comm= -p $1)"; $S $1 1 -file /private/tmp/s > /private/tmp/s.err 2>&1 || head -c 300 /private/tmp/s.err; grep -E "^ +[0-9+!:| ]+[A-Za-z_-]" /private/tmp/s | sed -E 's/^[ +!:|]+/ /; s/ \[0x[^]]*\]//; s/ load address.*//' | cut -c1-110 | tail -${2:-25}; }
try() { local c=$1 p i; : > /private/tmp/o; perl -e 'alarm 30; exec @ARGV' $c < /dev/null > /private/tmp/o 2>&1 & p=$!
  for i in $(seq 50); do sleep 0.1; kill -0 $p 2> /dev/null || break; done
  if kill -0 $p 2> /dev/null; then echo "$c: waits after 5 s"; [ -z "$DEEP" ] || { look $p 40; for d in $(pgrep -x trustd) $(pgrep -x securityd) $(pgrep -x syspolicyd); do look $d 30; done; }; kill -9 $p; wait $p 2> /dev/null; return 1
  else wait $p; i=$?; echo "$c: status $i, $((i ? 0 : 1)) $(tail -c 200 /private/tmp/o | tr '\n' ' ')"; return $i; fi; }
all() { cp p q; try "codesign -f -s - q"; try "codesign -v q"; try "codesign -v /bin/ls"; DEEP=1 try "codesign -v $N"; try "codesign -d --verbose=2 $N"; try "security find-identity"; try "security list-keychains"; try "codesign -v $N"; }
echo "== $1"; all
[ "$1" = plain ] && exit
launchctl list | awk '$1 != "-" {print $3}' | tr '\n' ' '; echo
ls -d /System/Library/Security/*.bundle /System/Library/Keychains/* /Library/Keychains/* /private/var/db/mds /private/var/db/crls /private/var/protected/trustd /private/var/db/SystemPolicy* 2>&1 | tr '\n' ' '; echo
[ "$2" = less ] || exit 0
for j in $(launchctl list | awk '$1 != "-" && $3 !~ /uvm|MobileFileIntegrity/ {print $3}'); do launchctl bootout system/$j 2> /dev/null; sleep 0.3; try "codesign -v $N" > /private/tmp/r 2>&1 && echo "without $j: works" || { echo "without $j: $(cut -c1-200 /private/tmp/r)"; f=$(grep -l ">$j<" /System/Library/LaunchDaemons/*.plist | head -1); launchctl bootstrap system "$f"; sleep 0.5; try "codesign -v $N" | cut -c1-120; }; done
launchctl list | awk '{print $1, $3}' | tr '\n' ' '; echo
T
sign() { sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout "$1" -- /bin/bash /private/var/tmp/sign.sh "$2" "$3" 2>&1 | cut -c1-900; }
for v in secure free; do t=hfs-sign$v-1; unset UVM_VMM_SECURE; [ $v = free ] || export UVM_VMM_SECURE=1
  HFS=hfslater DISKS=tools.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60; for f in sign.sh p sample-host; do sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put $f /private/var/tmp/$f; done; guest $t 'chmod 755 /private/var/tmp/p /private/var/tmp/sample-host; ls /System/Library/LaunchDaemons | tr "\n" " "' | cut -c1-3000
  sign 100 plain; guest $t 'kill -USR1 1'; sleep 10; sign 200 "launchd, $v" "$([ $v = secure ] && echo less)"; down $t
done
