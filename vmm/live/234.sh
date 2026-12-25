# The base of claude/uvm-runner-layers-nnsngh (908e31d2), whose launchd has none of Apple's jobs: hand-over to launchd, our agent still there, and the runner's three services from a layer.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
T=$PWD/theirs; [ -d "$T/vmm" ] || { git -C "$W" fetch -q --depth 1 origin 908e31d2e3e0278926a173faa6849b71fa3681ed && mkdir -p "$T" && git -C "$W" archive FETCH_HEAD vmm | tar -x -C "$T"; }; make -s -C "$T/vmm/hostbase"
theirs() { sudo rm -rf hfsnone; sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" GUEST="$W/vmm/guest/build" WARM="$WARM" "$T/vmm/hostbase/hostbase.sh" image hfsnone recovery | cut -c1-160; sudo chown -R "$(id -u)" hfsnone
  sudo rm -rf svc; sudo python3 "$W/vmm/recovery/service-layer.py" "$PWD/mnt" svc runner code-signing; sudo chown -R "$(id -u)" svc; }
mounted theirs; hdiutil create -quiet -ov -srcfolder svc -fs HFS+ -volname svc -layout GPTSPUD -format UDRW svc.dmg
python3 "$W/vmm/recovery/service-layer.py" --try code-signing > try.sh
for t in hfs-base-1 hfs-base-2; do
  HFS=hfsnone DISKS=svc.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | grep ROW | cut -c1-120
  guest $t 'ls /System/Library/LaunchDaemons /System/Library/LaunchAgents; ls /System/Library/LaunchDaemons.uvm-disabled | wc -l; id; (sleep 6; echo across) & kill -USR1 1; wait'
  for i in $(seq 60); do guest $t 'launchctl list > /dev/null' > /dev/null 2>&1 && break; sleep 0.1; done; sleep 2
  guest $t 'launchctl list; ps -axo pid,ppid,command | grep -v "ps -axo" | head -40; cat /private/var/log/uvm-agent.log | tail -5'
  python3 "$B/uvmctl.py" --vsock "vm-$t" put try.sh /private/var/tmp/try.sh 2> /dev/null || sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put try.sh /private/var/tmp/try.sh
  guest $t '/bin/bash /private/var/tmp/try.sh; curl -sS -m 20 -o /dev/null -w "%{http_code}\n" https://github.com'; down $t
done
