# An app with windows on Intel, in a VM without a screen, with the jobs that Terminal and Disk Utility opened their windows with on Apple silicon (kept_jobs, claude/apple-silicon-boot-wmwqgu): what of it is there, and which further services programs ask for in vain (windowed.py). In the second start launchd also writes to the serial line.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; HFS=hfslater
take() { rm -rf apps; mkdir -p apps/jobs; cp "$PWD"/mnt/System/Library/LaunchAgents/*.plist "$PWD"/mnt/System/Library/LaunchDaemons/*.plist apps/jobs/; echo '{"order": 10}' > apps/uvm-layer.json; ls -d mnt/System/Applications/*.app mnt/System/Applications/Utilities/*.app mnt/Applications/*.app; ls apps/jobs | wc -l; }
[ -f apps.dmg ] || { mounted take 2> /dev/null; hdiutil create -quiet -ov -srcfolder apps -fs HFS+ -volname apps -layout GPTSPUD -format UDRW apps.dmg; }
cat > win.c <<'X'
#include <ApplicationServices/ApplicationServices.h>
#include <servers/bootstrap.h>
#include <stdio.h>
int main(int c, char **v) {
	mach_port_t p; kern_return_t bad = bootstrap_look_up(bootstrap_port, "com.apple.windowserver.active", &p);
	if (c > 1) return bad != 0;
	printf("active window server: %d; ", bad); fflush(stdout);
	CGDirectDisplayID d[8]; uint32_t n = 0; CGError e = CGGetOnlineDisplayList(8, d, &n); printf("displays %d (%d); ", n, e); fflush(stdout);
	CFArrayRef a = CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID); printf("windows %ld\n", a ? CFArrayGetCount(a) : -1L);
	for (long i = 0; a && i < CFArrayGetCount(a); i++) {
		CFDictionaryRef w = CFArrayGetValueAtIndex(a, i); char o[80] = "", t[80] = ""; CFStringRef s; CGRect r = CGRectZero; CFDictionaryRef b;
		if ((s = CFDictionaryGetValue(w, kCGWindowOwnerName))) CFStringGetCString(s, o, sizeof o, kCFStringEncodingUTF8);
		if ((s = CFDictionaryGetValue(w, kCGWindowName))) CFStringGetCString(s, t, sizeof t, kCFStringEncodingUTF8);
		if ((b = CFDictionaryGetValue(w, kCGWindowBounds))) CGRectMakeWithDictionaryRepresentation(b, &r);
		printf("  %s '%s' %.0fx%.0f at %.0f,%.0f\n", o, t, r.size.width, r.size.height, r.origin.x, r.origin.y);
	}
	return 0; }
X
cc -O1 -w -arch x86_64 -mmacosx-version-min=11.0 -o win win.c -framework ApplicationServices && codesign -f -s - win
sudo -n python3 "$W/vmm/hosts/others.py"; start=com.apple.WindowServer
KEPT='^com\.apple\.(MobileFileIntegrity|trustd|trustd\.agent|cfprefsd\..*|notifyd|distnoted\..*|coreservicesd|lsd|coreservices\.launchservicesd|syslogd|WindowServer|hidd|fontd\..*|FontWorker|pboard|runningboardd|tccd|tccd\.system|secinitd|containermanagerd|containermanagerd\.system|displaypolicyd|diskarbitrationd|DiskArbitration\.diskarbitrationd|securityd|securityd\.system|secd|iconservices\..*|cvmsServ|audio\..*|powerd|UserEventAgent-System|systemstatusd|configd|sandboxd|security\.authhost|bsd\.dirhelper|xpc\.smd|pluginkit\.pkd)$'
for r in 0 1; do
  t=hfs-win-$r; args="$KCARGS uvm.layers=1"; unset SERIAL; [ $r = 0 ] || { args="serial=3 launchd_log_serial=1 ${KCARGS#serial=0} uvm.layers=1"; export SERIAL=$PWD/vm-$t/serial.log; }
  DISKS=apps.dmg:ro BOOT_ARGS="$args" one $t | grep ROW | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put win /private/var/tmp/win; guest $t 'chmod 755 /private/var/tmp/win; mkdir -p /private/var/log/com.apple.xpc.launchd /Library/Logs/DiagnosticReports; ls -la /private/var/log; sysctl kern.bootargs'
  guest $t 'kill -USR1 1'; for i in $(seq 80); do guest $t 'launchctl list > /dev/null' > one.txt 2>&1 && break; sleep 0.1; done; guest $t 'ls -laR /private/var/log | head -30'; grep -a "xpc.launchd" "vm-$t/serial.log" | head -5 | cut -c1-200
  python3 "$W/vmm/live/windowed.py" "$B/uvmctl.py" "vm-$t" apps/jobs "$KEPT" /System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal | tee windowed-$r.txt; cp windowed-$r.txt log/
  down $t
done
