# Full builds as a layer on plain recovery: a disk stands in for /System/Library and brings full macOS's libraries, which programs get from launchd's start on. Does the app build for iPhone?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; DEMAND=1 REST=1 "$T/mkmap.sh" rest cache jobs files 2>&1 | tail -1 | cut -c1-200; DEMAND=1 "$T/mkmap.sh" syslib syslib cache jobs files 2>&1 | tail -1 | cut -c1-200
export BOOT=rest SYSLIB=syslib MEM=6G; cp -c fresh.dmg work.dmg
simvm || { savelogs 803; exit 1; }
g "mount | grep System/Library; cat /var/run/uvm-layers/[0-9]*"
g -t 900 "/usr/local/uvm/app.sh device"; savelogs 803
