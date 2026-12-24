#now
# Which services Xcode's DTServiceHub can ask, and what launchd in the VM knows about each.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
h=/Applications/Xcode.app/Contents/SharedFrameworks/DVTInstrumentsFoundation.framework/Resources/DTServiceHub
h=$(readlink -f "$h"); names=$(strings -a "$h" | grep -oE '^(com|application)\.[A-Za-z0-9._-]+$' | sort -u); echo $names
ls "$(dirname "$h")" "$(dirname "$h")/../XPCServices" 2> /dev/null
echo "== jobs with these names here"; for n in $names; do grep -l "$n" /System/Library/LaunchDaemons/* /System/Library/LaunchAgents/* 2> /dev/null | sed "s|^|$n |"; done
sudo launchctl print system | grep -E "$(echo $names | tr ' ' '|')" | head -20
echo "== in the VM"
g -t 200 "launchctl print system > /tmp/sys; for n in $(echo $names); do grep -F \$n /tmp/sys | head -2; done; for p in \$(pgrep -x DTServiceHub); do launchctl procinfo \$p 2>/dev/null | grep -A12 -iE 'endpoints|bsm|parent' | head -30; lsmp -p \$p 2> /dev/null | grep -iE 'launchd|com\.' | head -30; done
echo '== jobs without a program'; for f in /System/Library/LaunchDaemons/*.plist; do p=\$(plutil -extract ProgramArguments.0 raw \$f 2> /dev/null || plutil -extract Program raw \$f 2> /dev/null); [ -n \"\$p\" ] && [ ! -e \"\$p\" ] && echo \"\${f##*/} \$p\"; done
cat /tmp/sys | grep -iE 'instruments|dtsec|devel|taskport' | head"
