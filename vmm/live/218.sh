# Code signing tools from a layer: the base has none of Apple's jobs, vmm/recovery/signing-layer.py makes a layer with them. With UVM_VMM_SECURE=1.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd|syspolicyd|ocspd|trustdFileHelper|taskgated|nsurlsessiond|networkd|systemkeychain|keybagd|usermanagerd|cryptexd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
K='^nothing$'; mounted withjobs hfsnone
layers() { python3 "$W/vmm/recovery/signing-layer.py" "$PWD/mnt" verify; python3 "$W/vmm/recovery/signing-layer.py" "$PWD/mnt" keychain --keychain; ls mnt/System/Library/LaunchDaemons | grep -iE "auth|secur|directory|keychain" | tr '\n' ' '; echo; }
rm -rf verify keychain; mounted layers; for l in verify keychain; do hdiutil create -quiet -ov -srcfolder $l -fs HFS+ -volname $l -layout GPTSPUD -format UDRW $l.dmg; done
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
[ -f p ] || { printf '#include <stdio.h>\nint main(void) { puts("whole program"); return 0; }\n' > p.c; cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o p p.c; }
printf '[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=uvm test signer\n[e]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > req.cnf
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 30 -config req.cnf 2> /dev/null; /usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -out id.p12 -passout pass:x; ls -la id.p12
cat > sign.sh <<'T'
cd /private/var/tmp; export HOME=/private/var/root; N=/Volumes/tools/node; TIMEFORMAT='%2R s'
try() { local t; t=$( { time perl -e 'alarm 30; exec @ARGV' "$@" < /dev/null > /private/tmp/o 2>&1; echo "status $?"; } 2>&1 | tr '\n' ' '); echo "$*: $t$(tail -c 200 /private/tmp/o | tr '\n' ' ')"; }
launchctl list | awk 'NR > 1 {print $3}' | tr '\n' ' '; echo; cat $N > /dev/null
cp p q; try codesign -f -s - q; try codesign -v q; try codesign -v /bin/ls; try codesign -v $N; try codesign -v $N; try codesign -v -R '=anchor apple generic' $N; try codesign -v -R '=anchor apple' $N; try spctl -a -t exec $N
perl -0pi -e 's/whole program/amend program/' q; try codesign -v q; cp p q
try security create-keychain -p x /private/var/tmp/t.keychain; try security unlock-keychain -p x /private/var/tmp/t.keychain; try security import id.p12 -k /private/var/tmp/t.keychain -P x -T /usr/bin/codesign; try security list-keychains -s /private/var/tmp/t.keychain
try security set-key-partition-list -S apple-tool:,apple: -s -k x /private/var/tmp/t.keychain; try security find-identity -p codesigning; try codesign -f -s "uvm test signer" --keychain /private/var/tmp/t.keychain q; try codesign -dvv q; try codesign -v q; try ./q
T
export UVM_VMM_SECURE=1
for v in verify keychain; do t=hfs-lay$v-1; HFS=hfsnone DISKS="tools.dmg:ro $v.dmg:ro" BOOT_ARGS="$KCARGS uvm.layers=2" one $t | cut -c1-60; for f in sign.sh p id.p12; do sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put $f /private/var/tmp/$f; done; guest $t 'chmod 755 /private/var/tmp/p; kill -USR1 1'; sleep 6
sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 200 -- /bin/bash /private/var/tmp/sign.sh 2>&1 | cut -c1-500; guest $t 'grep -i layer /private/var/log/uvm-*.log | tail -8; cat /var/run/uvm-layers/* | head -20'; down $t
done
