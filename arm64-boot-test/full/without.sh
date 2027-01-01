# What the full system does in starts without a window (without.h). Read after inside.sh, in the VM as root.

C=/Users/Shared/uvm-compiler
# On a copy of the test user's disk: nobody is logged in at the start, and launchd no longer starts the jobs in OFF.
bare() {
  defaults delete /Library/Preferences/com.apple.loginwindow autoLoginUser 2> /dev/null; rm -f /private/etc/kcpassword
  for j in $OFF; do
    case $j in system/*) launchctl print "$j" > /dev/null 2>&1 || fail "$V has no job $j" ;; esac
    launchctl disable "$j" || fail "launchctl disable $j"
  done
  if [ -s compiler.zip ]; then mkdir -p $C && unzip -q compiler.zip -d $C && chmod -R a+rX $C && chmod a+x $C/ziglang/zig || fail "the compiler"; fi
  launchctl print-disabled system | grep -E "tccd|sandboxd|runningboardd|powerd"; echo "DONE bare"; off
}

limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; } # SECONDS COMMAND
it() { # NAME WANTED COMMAND...: one line with good or bad, how long it took and what came
  name=$1 want=$2; shift 2; from=$(perl -MTime::HiRes=time -e 'print time'); came=$("$@" 2>&1); code=$?
  took=$(perl -MTime::HiRes=time -e 'printf "%.2f", time - $ARGV[0]' "$from")
  is=bad; [ $code = 0 ] && echo "$came" | grep -qE "$want" && is=good
  echo "TRY $name $is $took $(echo "$code: $came" | tr '\n\t' '  ' | cut -c1-160)"
}
tester() { limit "$1" sudo -u tester -H /bin/sh -c "$2"; } # SECONDS LINE

# Counted first, so that the tries below don't count.
count() {
  ps -Ao comm= > ps.txt; echo "COUNT processes $(grep -c . ps.txt)"
  vm_stat | awk '/page size of/ { s = $8 } /^Anonymous pages|^Pages wired down|^Pages occupied by compressor/ { n += $NF } END { printf "COUNT memory %.0f\n", n * s / 1048576 }'
  for s in runningboardd tccd sandboxd powerd; do pgrep -x $s > /dev/null && echo "COUNT $s 1" || echo "COUNT $s 0"; done
  it commands "^$V$" limit 20 sw_vers -productVersion
  it user "^uvm$" tester 20 'cd && echo uvm > a-file && cat a-file && rm a-file'
  it documents "^uvm$" tester 20 'cd && echo uvm > Documents/a-file && cat Documents/a-file && rm Documents/a-file'
  it sandbox "^refused$" tester 20 'sandbox-exec -p "(version 1)(allow default)(deny file-write*)" /usr/bin/touch /private/tmp/must-not 2> /dev/null; [ -e /private/tmp/must-not ] && echo written || echo refused'
  it image "^uvm$" limit 60 /bin/sh -c 'rm -f i.dmg; hdiutil create -quiet -size 8m -fs APFS -volname uvm-try i.dmg && hdiutil attach -quiet -nobrowse i.dmg && echo uvm > /Volumes/uvm-try/a && cat /Volumes/uvm-try/a && hdiutil detach -quiet /Volumes/uvm-try'
  it address "^[0-9]+\." limit 20 ipconfig getifaddr en0
  it network "^[1-5][0-9][0-9]$" limit 40 curl -sS -m 30 -o /dev/null -w '%{http_code}' "https://${SITE:-swscan.apple.com}/"
  if [ -d $C ]; then
    printf '#include <stdio.h>\nint main(void) { puts("built"); return 0; }\n' > built.c; chmod a+r built.c
    it build "^built$" tester 300 "cd && $C/ziglang/zig cc -O2 -o built /private/tmp/built.c && ./built"
  fi
  ls /Library/Logs/DiagnosticReports 2> /dev/null | grep -E '\.(ips|panic|crash)$' | sed -E 's/[-_]20[0-9][0-9]-.*//' | sort | uniq -c | awk '{ print "REPORT " $2 " " $1 }'
  echo "DONE count"
}
