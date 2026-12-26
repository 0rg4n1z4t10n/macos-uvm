# The smaller library cache: why ibtool and actool end at once with it (807).
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; export BOOT=slim MEM=6G; cp -c fresh.dmg work.dmg; simvm | tail -1
g -t 100 'export DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer; for t in actool ibtool; do $DEVELOPER_DIR/usr/bin/$t --version; echo "$t rc $?"; done 2>&1 | cut -c1-500 | tail -20; DYLD_PRINT_LIBRARIES=1 $DEVELOPER_DIR/usr/bin/actool --version 2>&1 | tail -4 | cut -c1-300; grep -aiE "actool|ibtool" /var/log/system.log | tail -12 | cut -c1-400; ls -t /Library/Logs/DiagnosticReports | head -4'
g -t 20 'f=$(ls -t /Library/Logs/DiagnosticReports/*ctool* 2> /dev/null | head -1); [ -z "$f" ] || head -c 6000 "$f"' > log/actool811.txt; sudo tail -c 60000 vm/serial.log | grep -aiE "cs_invalid|CODE SIGN|actool|killed" | tail -8 | cut -c1-300; down
