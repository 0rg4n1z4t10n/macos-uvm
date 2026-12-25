#now
# Beside script 708: what SpringBoard, which the iPhone's start waits for, and backboardd wait on.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 55 'for n in SpringBoard backboardd; do p=$(ps axo pid,command | grep -E "/$n( |\$)" | grep -v grep | head -1 | awk "{print \$1}"); echo "== $n $p"; sample $p 1 -mayDie -file /tmp/$n.txt > /dev/null 2>&1; grep -vE "^ +[+!:| ]*[0-9]+ (start_wqthread|_pthread_wqthread|__workq_kernreturn)" /tmp/$n.txt | sed -n "/Call graph/,/Total number/p" | cut -c1-190 | head -90; done'
S=/Volumes/ios/Library/Developer/CoreSimulator/Profiles/Runtimes
g -t 20 'grep -aE "Service (exited|only ran)|throttl|penalty" /var/log/system.log /private/var/root/Library/Logs/CoreSimulator/*/system.log 2> /dev/null | sed -E "s/.*(com\.apple\.[A-Za-z0-9.]*).*: /\1 /" | cut -c1-140 | sort | uniq -c | sort -rn | head -12'
