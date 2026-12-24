# What works with only our process 1 and its services, code signing checks on, and the same after handing over to Apple's launchd.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
node=$(ls -d "$RUNNER_TOOL_CACHE"/node/*/x64/bin/node 2>/dev/null | tail -1); [ -x "$node" ] || node=$(command -v node); node=$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$node")
codesign -dv "$node" 2>&1 | grep -E "Authority|Signature|flags|Identifier"; cp "$node" node-dev; cp "$node" node-adhoc; codesign -f -s - node-adhoc
tryall() {
  echo "== $1"
  while IFS= read -r c; do [ -n "$c" ] || continue
    s=$(python3 -c 'import time; print(time.time())'); o=$(uc exec --timeout 20 -- /bin/sh -c "$c" 2>&1 < /dev/null); r=$?
    python3 - "$s" "$r" "$c" "$o" <<'P'
import sys, time
s, r, c, o = sys.argv[1:]; print("%-4s %6.2f s  %-60s | %s" % ("ok" if r == "0" else "x " + r, time.time() - float(s), c[:60], " / ".join(o.split("\n"))[:150]))
P
  done <<'L'
id
sw_vers -productVersion
ls -la /Users /tmp /var/folders | head -5
mktemp -d
/usr/bin/true
/Volumes/x/node-dev --version
/Volumes/x/node-adhoc -e 'require("dns").lookup("github.com", (e, a) => console.log(e || a))'
/Volumes/x/node-adhoc -e 'require("https").get("https://github.com", r => { console.log(r.statusCode); process.exit(0) })'
curl -sS -m 15 -o /dev/null -w '%{http_code}' https://github.com
security find-certificate -a /System/Library/Keychains/SystemRootCertificates.keychain | grep -c labl
security verify-cert -u https://github.com 2>&1 | tail -1
codesign -v /bin/ls
codesign -v /Volumes/x/node-dev
defaults read /System/Library/CoreServices/SystemVersion ProductVersion
defaults write com.github.uvm.test a 1; defaults read com.github.uvm.test a
hdiutil create -quiet -size 10m -fs HFS+ -volname t /tmp/t.dmg && hdiutil attach /tmp/t.dmg | tail -1
diskutil list | head -3
sw=$(sysctl -n hw.ncpu); echo $sw cpus
perl -e 'print "perl $]\n"'
tar --version
logger hello; log show --last 1m 2>&1 | tail -1
launchctl print system 2>&1 | head -2
scutil --dns | head -3
pkgutil --pkgs 2>&1 | head -2
pwd_mkdb -h 2>&1 | head -1; dscl . -read /Users/root UserShell
su root -c 'echo su works'
sudo -n true
date; ls -la /etc/localtime
softwareupdate --history 2>&1 | head -2
L
}
put() { for f in node-dev node-adhoc; do uc put $f /Volumes/x/$f; uc exec -- /bin/chmod 755 /Volumes/x/$f; done; }
image signed JOB=agent TRIM=1
uc exec -- /bin/mkdir -p /Volumes/x; uc exec -- /sbin/mount_tmpfs -s 400000000 /Volumes/x; put
tryall "process 1 alone"
grep -a -i -E "amfi|amfid|killed|cs_" vm/serial.log | cut -c1-200 | tail -12
sudo rm -f vm/vsock/00000002.*; python3 "$B/uvmctl.py" --vsock vm wait-ready --timeout 60 > vm/ready2.json 2>&1 & w=$!
sleep 1; uc exec --timeout 10 -- /bin/kill -USR1 1; wait $w; sleep 15
uc exec -- /bin/sh -c 'mount | grep Volumes/x' || { uc exec -- /bin/mkdir -p /Volumes/x; uc exec -- /sbin/mount_tmpfs -s 400000000 /Volumes/x; put; }
tryall "launchd, 15 s after the hand-over"
uc exec -- /bin/sh -c 'ps ax -o pid,rss,comm' > log/112-ps.txt
