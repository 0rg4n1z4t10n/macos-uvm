# The smaller library cache: its size, then a VM that starts from it, builds the app and runs the unit tests.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; "$T/usedlibs.sh" static "$OUT/static" 2>&1 | tail -40 || exit 1
c=$(find "$OUT/static" -type d -name dyld | head -1); du -sh "$c"; du -shA "$c"
CACHE_DIR=$c DEMAND=1 "$T/mkmap.sh" slim cache jobs files 2>&1 | tail -2 | cut -c1-300
export BOOT=slim
simvm || { savelogs 706; exit 1; }
g -t 1200 "/usr/local/uvm/app.sh sim"; g -t 1200 "/usr/local/uvm/app.sh device"
g -t 1000 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot706.txt; grep -E "^boot" log/boot706.txt
g -t 900 "/usr/local/uvm/app.sh test"; savelogs 706
g "grep -a 'not in dyld cache' /var/log/system.log /uvm/work/*.log | cut -c1-250 | sort | uniq -c | sort -rn | head"
