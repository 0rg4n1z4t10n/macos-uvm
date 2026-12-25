# Code signing checks off from the start, which Pedro allows for speed: today's defaults (now), cs_enforcement_disable=1 (cs), amfi_get_out_of_my_way=1 (amfi) and both (off), five starts each in turns. Then, with a disk that has them: do GitHub's own Node, curl, git and the runner work without launchd and its three services, against now with launchd, and how long does each first start take?
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
[ -s hfslater/image.json ] || { sudo rm -rf hfs*; mounted withjobs hfslater; cat hfslater/disk.img > /dev/null; }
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
turns "281 282 283 284 285" "now cs amfi off" none
python3 "$H/ci/marks.py" <(grep -E -- "-28[1-5] " log/rows.txt) now cs amfi off; python3 "$H/ci/hostspeed.py" <(grep -E -- "-28[1-5] " log/rows.txt) log now cs amfi off
R=$(ls -d ~/actions-runner/cached ~/actions-runner 2> /dev/null | while read -r d; do [ -x "$d/bin/Runner.Listener" ] && echo "$d" && break; done); N=$(ls -d "$R"/externals/node2*/bin/node | tail -1); G=/Library/Developer/CommandLineTools/usr; ls -d "$R" "$N" "$G/bin/git"
if [ ! -f tools.dmg ]; then
  mkdir -p tools/git/bin tools/git/libexec tools/git/share; cp -RL "$R/bin" tools/runner; cp "$N" tools/node; cp -R $G/bin/git tools/git/bin/; cp -R $G/libexec/git-core tools/git/libexec/; cp -R $G/share/git-core tools/git/share/; du -sh tools
  for f in tools/node tools/runner/Runner.Listener tools/git/bin/git; do codesign -dv "$f" 2>&1 | grep -E "^(Identifier|CodeDirectory|TeamIdentifier)" | tr '\n' ' '; echo; done
  hdiutil create -quiet -srcfolder tools -fs HFS+ -volname tools -layout GPTSPUD -format UDRW tools.dmg
fi
try() { # NAME: each first start and a second one
  guest "$1" 'cd /Volumes/tools && export HOME=/private/var/root GIT_EXEC_PATH=/Volumes/tools/git/libexec/git-core TIMEFORMAT=%2R; for c in "./node --version" "./node -e console.log(require(\"crypto\").createHash(\"sha256\").update(\"a\").digest(\"hex\").length)" "curl -sS -o /dev/null -w %{http_code} https://github.com" "./git/bin/git --version" "./git/bin/git ls-remote https://github.com/0rg4n1z4t10n/macos-uvm HEAD" "./runner/Runner.Listener --version" "codesign -v ./node" "codesign -v /bin/ls"; do for i in 1 2; do s=$(perl -MTime::HiRes=time -e "\$t = time; \$SIG{ALRM} = sub { kill 9, \$p; }; \$p = fork; if (!\$p) { exec @ARGV } alarm 25; waitpid \$p, 0; printf qq( [status %d signal %d, %.2f s]), \$? >> 8, \$? & 127, time - \$t" $c 2>&1 | tr "\n" " " | cut -c1-200); echo "  $c: $s"; done; done' 2>&1
}
for r in 1 2; do for v in off amfi; do t=hfs-tools$v-$r; a=$AMFI; [ $v = amfi ] || a="$CS $AMFI"
  HFS=hfslater DISKS=tools.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1 $a" one $t | cut -c1-60; echo "== $v, no launchd"; try $t; down $t
done; done
t=hfs-toolsnow-1; HFS=hfslater DISKS=tools.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60
guest $t 'kill -USR1 1'; s=$(now); until guest $t 'launchctl print system/com.apple.trustd' 2> /dev/null | grep -q "state = running"; do sleep 0.2; python3 -c "import sys, time; sys.exit(time.time() - $s > 40)" || break; done; python3 -c "import time; print('== now, launchd and trustd up after %.1f s' % (time.time() - $s))"; try $t; down $t
