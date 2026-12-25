# GitHub's runner against api.github.com: which of Apple's jobs lets .NET accept the certificate, and what does it say without them?
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd|syspolicyd|ocspd|trustdFileHelper|taskgated|nsurlsessiond|networkd|systemkeychain|keybagd|usermanagerd|cryptexd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
K='^nothing$'; [ -s hfsnone/image.json ] || mounted withjobs hfsnone
ONLY='runner keychain network accounts'; RECIPES=$(cd "$W/vmm/recovery/services"; ls *.json | sed 's/.json//')
layers() { local r; python3 - "$PWD/mnt" <<'P'
import pathlib, plistlib, sys
print("jobs:", *sorted(filter(None, (plistlib.loads(p.read_bytes()).get("Label") for p in pathlib.Path(sys.argv[1], "System/Library/LaunchDaemons").glob("*.plist")))))
P
  for r in $RECIPES; do rm -rf "$r"; python3 "$W/vmm/recovery/service-layer.py" "$PWD/mnt" "$r" "$r" > /dev/null || rm -rf "$r"; done; }
mounted layers; for r in $RECIPES; do [ -d "$r" ] || continue; hdiutil create -quiet -ov -srcfolder "$r" -fs HFS+ -volname "$r" -layout GPTSPUD -format UDRW "$r.dmg"; done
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
cat > run.sh <<'T'
cd /Volumes/tools/runner; export HOME=/private/var/tmp RUNNER_ALLOW_RUNASROOT=1; rm -rf ../_diag
./Runner.Listener configure --unattended --url https://github.com/0rg4n1z4t10n/macos-uvm --token none --name try 2>&1 | grep -v '[|_]' | grep . | tail -4; grep -hE "Exception|rror" ../_diag/*.log | cut -c1-330 | sort | uniq -c | sort -rn | head -${1:-8}
T
python3 "$W/vmm/recovery/service-layer.py" --try accounts > try.sh
t=hfs-runnerset-1; rm -f rw.dmg; cp -c tools.dmg rw.dmg; HFS=hfsnone DISKS="rw.dmg network.dmg:ro keychain.dmg:ro accounts.dmg:ro" BOOT_ARGS="$KCARGS uvm.layers=4" one $t | cut -c1-60
vm() { sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 100 -- /bin/bash "$@" 2>&1 | cut -c1-500; }
for f in run.sh try.sh; do sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put $f /private/var/tmp/$f; done
guest $t "ls -la /etc/pam.d /usr/lib/pam | head -40"; echo "== accounts"; vm /private/var/tmp/try.sh; echo "== runner without launchd"; vm /private/var/tmp/run.sh 14
guest $t 'mkdir -p /private/var/tmp/off; kill -USR1 1'; sleep 6; echo "== all of network and keychain"; vm /private/var/tmp/run.sh
for j in com.apple.mDNSResponderHelper.reloaded com.apple.notifyd com.apple.bsd.dirhelper com.apple.MobileFileIntegrity com.apple.securityd com.apple.trustd; do guest $t "launchctl bootout system/$j"; echo "== without $j too"; vm /private/var/tmp/run.sh 3; done; down $t
