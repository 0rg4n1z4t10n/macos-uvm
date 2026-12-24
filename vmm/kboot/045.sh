# direct-boot.sh, the one command: (1) our image from 044 with the agent, (2) Apple's recovery image as
# downloaded (a .dmg made from this Mac's BaseSystem), stock launchd. One VM at a time.
cd "$OUT"
D="$GITHUB_WORKSPACE/vmm/ci/direct-boot.sh" B="$GITHUB_WORKSPACE/vmm/ci"
"$B/vm-down.sh" > /dev/null 2>&1
t0=$(python3 -c 'import time; print(time.time())')
NET=1 BOOT_ARGS=serial=0 NETKEY=com.apple.security.uvm-names-network-interfaces "$D" rec-quiet.cdr dvm1
sudo python3 "$B/uvmctl.py" --vsock dvm1 --wait 60 exec -- /bin/sh -c 'sw_vers -productVersion; uname -v | cut -c1-60; sysctl -n kern.uuid; ioreg -rd1 -c IOPlatformExpertDevice | grep IOPlatformUUID'
python3 -c "import time; print('first command answered %.2f s after direct-boot.sh started' % (time.time() - $t0))"
cat dvm1/system-id; echo
"$D" --stop dvm1
ls -la dvm1
rm -f apple.dmg; hdiutil convert -quiet vm/BaseSystem.cdr -format UDZO -o apple.dmg && ls -la apple.dmg
BOOT_ARGS="serial=3 -v" "$D" apple.dmg dvm2
sleep 75
grep -anE "Darwin Kernel|BSD root|launchd|Copyright|panic|IOPlatformUUID" dvm2/serial.log | head -12; tail -c 1500 dvm2/serial.log
"$D" --stop dvm2
cp dvm2/serial.log "${LOGDIR:-log}/serial-direct-apple.log"
