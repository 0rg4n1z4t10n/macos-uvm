# The smaller library cache, its files root's in the VM this time: a start, and the app built for iPhone.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; "$T/usedlibs.sh" static "$OUT/static" > slim.txt 2>&1 || { tail slim.txt; exit 1; }; tail -4 slim.txt | cut -c1-200
CACHE_DIR=$(find "$OUT/static" -type d -name dyld | head -1) DEMAND=1 "$T/mkmap.sh" slim cache jobs files 2>&1 | tail -1 | cut -c1-300
export BOOT=slim MEM=6G; cp -c fresh.dmg work.dmg
simvm || { savelogs 807; tail -c 1500 log/807-serial.log; exit 1; }
g -t 900 "/usr/local/uvm/app.sh device"; savelogs 807
g "grep -ah 'not in dyld cache' /var/log/system.log /uvm/work/*.log | grep -oE '/[^ ]*\.(framework|dylib)[^ ]*' | sort | uniq -c | sort -rn | head -12"
