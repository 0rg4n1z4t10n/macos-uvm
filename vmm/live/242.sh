# Every signal at its default and none blocked in a command, also with a terminal and as a user; then defaults and a temporary folder without any of Apple's jobs, then with the settings layer.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; HFS=hfslater
cat > sig.c <<'X'
#include <signal.h>
#include <stdio.h>
int main(void) {
	struct sigaction a; sigset_t m; int bad = 0; sigprocmask(SIG_BLOCK, 0, &m);
	for (int s = 1; s < NSIG; s++) {
		if (!sigaction(s, 0, &a) && a.sa_handler != SIG_DFL) bad++, printf("signal %d isn't at its default\n", s);
		if (sigismember(&m, s)) bad++, printf("signal %d is blocked\n", s);
	}
	printf("%d signals looked at, %d wrong\n", NSIG - 1, bad); return bad; }
X
cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o sig sig.c && codesign -f -s - sig; echo "here on the Mac: $(./sig)"
t=hfs-sig-0; BOOT_ARGS="$KCARGS" one $t | cut -c1-60; c() { sudo python3 "$B/uvmctl.py" --vsock "vm-$t" "$@"; }; c put sig /private/var/tmp/sig; c exec -- /bin/chmod 755 /private/var/tmp/sig
for a in "" "--tty" "--user 501:20"; do echo "exec $a: $(c exec $a -- /private/var/tmp/sig < /dev/null 2>&1 | tail -3)"; done
guest $t 'kill -USR1 1'; sleep 3; echo "after launchd: $(c exec -- /private/var/tmp/sig < /dev/null 2>&1 | tail -3)"; down $t
python3 "$W/vmm/recovery/service-layer.py" --try settings > try.sh
layer() { rm -rf settings; python3 "$W/vmm/recovery/service-layer.py" "$PWD/mnt" settings settings; }
mounted layer; hdiutil create -quiet -ov -srcfolder settings -fs HFS+ -volname settings -layout GPTSPUD -format UDRW settings.dmg
t=hfs-settings-5; DISKS=settings.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put try.sh /private/var/tmp/try.sh
W2='echo "avoid: ${__CFPREFERENCES_AVOID_DAEMON:-no}"; defaults write com.github.uvm.try word '; R2='; defaults read com.github.uvm.try word; mktemp -d -t x; ls -la /var/folders/zz'
guest $t "$W2 a $R2"; guest $t 'kill -USR1 1'; sleep 3; guest $t "$W2 b $R2"; guest $t '/bin/bash /private/var/tmp/try.sh; launchctl list'; down $t
