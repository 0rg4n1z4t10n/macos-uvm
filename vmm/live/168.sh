# On the HFS+ base: extra disks (an HFS+ layer, an APFS data disk), the Data volume, and the hand-over to launchd with a command running across it. Two starts.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; declare -F mounted > /dev/null || eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; wc -l jobs.spec; EXTRA=$PWD/jobs.spec hfsimage hfsjobs; }
mounted withjobs; ls -l hfsjobs/disk.img; mv hfs hfs-plain 2> /dev/null; ln -sfn hfsjobs hfs
[ -f layer.dmg ] || hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer.dmg
[ -f data.dmg ] || hdiutil create -quiet -size 256m -fs APFS -volname data -layout GPTSPUD data.dmg
export DISKS="layer.dmg data.dmg"
for r in 1 2; do
  t=hfs-jobs$r; BOOT_ARGS="$KCARGS" one $t
  guest $t 'cat /var/run/uvm-disks.txt; mount; echo a > /Volumes/layer1/f$$ && echo layer1 written; echo b > /Volumes/data/f$$ && echo data written; echo c > /private/var/tmp/x && echo Data volume written; ls -ld /Users /private/var/tmp; ls /Volumes/layer1 /Volumes/data; ps axo pid,ppid,command | tail -12'
  (sudo python3 "$B/uvmctl.py" --vsock vm-$t exec --timeout 60 -- /bin/sh -c 'for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo $i; sleep 1; done; echo went on across it' | tail -1) & l=$!
  (n=0; for i in $(seq 60); do sudo python3 "$B/uvmctl.py" --vsock vm-$t exec --timeout 10 -- /usr/bin/true || n=$((n + 1)); done; echo "60 short commands across it, $n failed") & m=$!
  sleep 1; guest $t 'kill -USR1 1'; wait $l $m
  guest $t 'ps axo pid,ppid,etime,command | head -40; launchctl list | head -40; cat /var/run/uvm-net.txt; mount; ls /Volumes; curl -s -o /dev/null -w "%{http_code} in %{time_total} s\n" https://github.com; cat /private/var/tmp/x; dmesg | tail -8'
  tail -c 1500 vm-$t/serial.log; down $t
done
rm hfs; mv hfs-plain hfs 2> /dev/null; true
