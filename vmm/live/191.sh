# Ten switches to launchd with a layer that brings a service, a command running across each: does the agent always answer again, is the layer always mounted? The second start has the first one's layer, whose VM was killed, and every third one has it read-only. Only what went wrong is shown in full.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; declare -F mounted > /dev/null || eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; wc -l jobs.spec; EXTRA=$PWD/jobs.spec hfsimage hfsjobs; }
rm -rf hfs*; mounted withjobs
[ -f layer.dmg ] || hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer.dmg
d=$(hdiutil attach -nobrowse layer.dmg | awk '/layer1/ {print $1}'); mkdir -p /Volumes/layer1/bin /Volumes/layer1/jobs; printf '#!/bin/sh\necho tool of the layer\n' > /Volumes/layer1/bin/uvmtool; chmod 755 /Volumes/layer1/bin/uvmtool
echo '{"path": ["bin"], "services": ["jobs/com.github.uvm.test.plist"]}' > /Volumes/layer1/uvm-layer.json
plutil -create xml1 /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert Label -string com.github.uvm.test /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert ProgramArguments -json '["/bin/sh","-c","id > /private/var/tmp/job; date >> /private/var/tmp/job"]' /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert RunAtLoad -bool true /Volumes/layer1/jobs/com.github.uvm.test.plist; ls -lR /Volumes/layer1 | head -20; hdiutil detach "$d"
[ -f data.dmg ] || hdiutil create -quiet -size 256m -fs APFS -volname data -layout GPTSPUD data.dmg
cp -c layer.dmg clean.dmg; export HFS=hfsjobs LIMIT=40 DISKS=layer.dmg; vm() { perl -e 'alarm shift; exec @ARGV' 15 sudo python3 "$B/uvmctl.py" --vsock vm-$t exec --timeout 10 -- "$@" 2>&1; }
bad=0
for r in 1 2 3 4 5 6 7 8 9 10; do
  t=hfs-soak$r; [ $r = 2 ] || { rm layer.dmg; cp -c clean.dmg layer.dmg; }; DISKS=layer.dmg; [ $((r % 3)) != 0 ] || DISKS=layer.dmg:ro; BOOT_ARGS="$KCARGS uvm.layers=1" one $t | grep ROW | cut -c1-60
  sudo python3 "$B/uvmctl.py" --vsock vm-$t exec --timeout 60 -- /bin/sh -c 'cat /var/run/uvm-disks.txt /var/run/uvm-disks.log; ls /dev/disk*; mount; (sleep 0.5; kill -USR1 1) & sleep 14; echo inside; netstat -an -f vsock | grep 7070; cat /private/var/log/uvm-agent.log; ps axo pid,ppid,etime,command | grep -E "[u]vm-init|launchd"; launchctl print system/com.github.uvm.agent | grep -E "state|runs|last|pid"' > inside.txt 2>&1 & l=$!
  sleep 1; ok=0 no=0; : > outside.txt; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do if vm /bin/echo "answer $i" > one.txt; then ok=$((ok + 1)); else s=$?; no=$((no + 1)); echo "$i $(date +%T) status $s $(tail -1 one.txt)" >> outside.txt; [ $no != 1 ] || vm /bin/sh -c 'echo by sh; /bin/echo by echo; echo $?; /usr/bin/true; echo $?; ls -l /bin/echo; codesign -v /bin/echo 2>&1; dmesg | tail -12' >> outside.txt; fi; sleep 0.5; done; wait $l
  mounted=$(grep -c "on /Volumes/layer1" inside.txt); job=$(vm /bin/cat /private/var/tmp/job | grep -c uid); echo "SOAK $r: $ok answers, $no failed, layer $mounted, its service $job"
  if [ $no != 0 ] || [ $mounted = 0 ] || [ $job = 0 ]; then bad=$((bad + 1)); cat outside.txt inside.txt | cut -c1-240; vm /bin/sh -c 'cat /private/var/log/uvm-agent.log; ps axo pid,ppid,etime,command | grep "[u]vm"' | cut -c1-200; fi; down $t
done; echo "$bad of 10 went wrong"
