# Again with room found for the second check: hand-over to launchd with a kernel whose network driver takes Apple's entitlement and ours: does the network come back, with a small set of recovery's services.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
[ -f node-dev ] || cp "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$(command -v node)")" node-dev
putnode() { uc exec -- /bin/sh -c 'mkdir -p /Volumes/x && { mount | grep -q Volumes/x || mount_tmpfs -s 200000000 /Volumes/x; }'; uc put node-dev /Volumes/x/node; uc exec -- /bin/chmod 755 /Volumes/x/node; }
try() { echo "== $1"; uc --wait 20 exec --timeout 100 -- /bin/sh -c 't() { s=$(perl -MTime::HiRes=time -e "print time" 2>/dev/null || date +%s); "$@" 2>&1 | head -2 | cut -c1-150; echo "   ^ $*" | cut -c1-120; }
  t /Volumes/x/node --version; t curl -sS -m 10 -o /dev/null -w "%{http_code} name %{time_namelookup} s, all %{time_total} s\n" https://github.com; t defaults read /System/Library/CoreServices/SystemVersion ProductVersion
  t hdiutil create -size 10m -fs HFS+ -volname t /tmp/t.dmg; t security find-certificate -c "Apple Root CA" /System/Library/Keychains/SystemRootCertificates.keychain; t dscl . -read /Users/root UserShell; launchctl list | wc -l; ps ax | wc -l; ifconfig en0 | grep inet; cat /etc/resolv.conf | grep -v "^#"'; }
over() { sudo rm -f vm/vsock/00000002.*; python3 "$B/uvmctl.py" --vsock vm wait-ready --timeout 60 > vm/ready2.json 2>&1 & local w=$!
  sleep 1; python3 -c 'import time; print(time.time())' > vm/t1; uc exec --timeout 10 -- /bin/kill -USR1 1; wait $w
  python3 -c 'import json; t=float(open("vm/t1").read()); r=json.loads(open("vm/ready2.json").readline()); print("== agent back under launchd %.2f s after the signal" % (r["host_time"]-t))'
  for i in $(seq 30); do uc exec --timeout 5 -- /usr/bin/perl -e 'exit !gethostbyname("github.com")' && { python3 -c 'import time; print("names found %.1f s after the signal" % (time.time() - float(open("vm/t1").read())))'; break; }; sleep 0.5; done; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
image few JOB=agent TRIM=1 BOOT_ARGS=serial=0 DISABLE="^(?!.*($K))"; grep -a "accept\|no room" vm/vm-up.out; putnode; over "a small set"; try "a small set"; uc exec -- /bin/launchctl list
echo "== which programs run, without and with amfi_allow_any_signature=1"
L="$GITHUB_WORKSPACE/vmm/guest/build/lookup"; rm -rf sig; mkdir sig
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.networking.ionetworkstack.user-client</key><true/></dict></plist>' > sig/ent.plist
cp "$L" sig/adhoc; codesign -f -s - sig/adhoc; cp "$L" sig/apple-ent; codesign -f -s - --entitlements sig/ent.plist sig/apple-ent
cp "$L" sig/unsigned; codesign --remove-signature sig/unsigned; cp sig/adhoc sig/tampered
python3 -c 'd=bytearray(open("sig/tampered","rb").read()); i=d.rfind(b"started"); d[i]^=1; open("sig/tampered","wb").write(d)'; cp node-dev sig/developer
for a in "" " amfi_allow_any_signature=1"; do
  boot few "sig${a:+-any}" BOOT_ARGS="serial=0$a"; uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 200000000 /Volumes/x'
  for p in adhoc apple-ent unsigned tampered developer; do uc put "sig/$p" "/Volumes/x/$p"; [ $p = developer ] && arg=--version || arg="-t github.com"; echo "$p: $(uc exec --timeout 20 -- /bin/sh -c "chmod 755 /Volumes/x/$p; /Volumes/x/$p $arg 2>&1 | tail -1; echo; codesign -dv /Volumes/x/$p 2>&1 | grep -c flags" | tr '\n' ' ')"; done
done
