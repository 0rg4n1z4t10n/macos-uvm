#now
# Beside script 708: what the Simulator layer's iPhone is doing.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 50 'uptime; tail -8 /tmp/bs.txt; echo ==; tail -30 /tmp/profile.txt | cut -c1-150; echo ==; ps axo %cpu,time,rss,command | sort -rn | head -14 | cut -c1-150; ls /uvm/disabled.plist /private/var/tmp; ls -t /Library/Logs/DiagnosticReports /var/root/Library/Logs/DiagnosticReports | head -8; ps ax | grep -c coreaudiod'
