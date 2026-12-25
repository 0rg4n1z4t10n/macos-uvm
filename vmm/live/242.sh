# Defaults and a temporary folder without any of Apple's jobs, then with the settings layer.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfsquick code; HFS=hfsquick
python3 "$W/vmm/recovery/service-layer.py" --try settings > try.sh
layer() { rm -rf settings; python3 "$W/vmm/recovery/service-layer.py" "$PWD/mnt" settings settings; }
mounted layer; hdiutil create -quiet -ov -srcfolder settings -fs HFS+ -volname settings -layout GPTSPUD -format UDRW settings.dmg
t=hfs-settings-5; DISKS=settings.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put try.sh /private/var/tmp/try.sh
W2='echo "avoid: ${__CFPREFERENCES_AVOID_DAEMON:-no}"; defaults write com.github.uvm.try word '; R2='; defaults read com.github.uvm.try word; mktemp -d -t x; ls -la /var/folders/zz'
guest $t "$W2 a $R2"; guest $t 'kill -USR1 1'; sleep 3; guest $t "$W2 b $R2"; guest $t '/bin/bash /private/var/tmp/try.sh; launchctl list'; down $t
