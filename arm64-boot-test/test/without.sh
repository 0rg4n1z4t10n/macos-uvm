#!/bin/bash
# without.sh: what full/without.sh does in the VM, with stand-ins for macOS's programs: which jobs go, what is counted, and that a fault and a wait without end are seen as bad.
set -euo pipefail
cd "$(dirname "$0")/.."; t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/bin" "$t/vm"
put() { printf '#!/bin/bash\n%s\n' "$2" > "$t/bin/$1"; chmod +x "$t/bin/$1"; }
put launchctl "echo \"\$*\" >> $t/jobs; [ \"\$*\" != 'print system/com.apple.gone' ]"
put defaults "echo \"defaults \$*\" >> $t/jobs"
put shutdown :; put sync :
put sw_vers 'echo 26.6.2'
put ps 'printf "/sbin/launchd\n/usr/libexec/powerd\n/bin/ps\n"'
put pgrep '[ "$2" = powerd ]'
put vm_stat 'printf "Mach Virtual Memory Statistics: (page size of 16384 bytes)\nPages free: 9.\nPages wired down:        6400.\nAnonymous pages:       12800.\nFile-backed pages: 77.\nPages stored in compressor:  999.\nPages occupied by compressor:  64.\n"'
put sudo 'shift 2; shift; exec "$@"'
put sandbox-exec 'exit 1'
put hdiutil 'echo "attach failed"; exit 1'
put ipconfig 'echo 192.168.127.2'
put curl 'sleep 30'
sed "s#^cd /private/tmp .*#cd $t/vm#" full/inside.sh | sed 's/sleep [0-9]*;//g' > "$t/in.sh"
sed "s/limit 40 curl/limit 1 curl/; s#/Library/Logs/DiagnosticReports#$t/reports#" full/without.sh | sed "s#^C=.*#C=$t/compiler#; s#/private/tmp/built.c#$t/vm/built.c#g" >> "$t/in.sh"
mkdir "$t/reports"; touch "$t/reports/DumpPanic-2027-01-01-120000.ips" "$t/reports/DumpPanic_2027-01-01-120200_x.ips" "$t/reports/a.txt"
export PATH="$t/bin:$PATH" HOME="$t/vm"; mkdir "$t/vm/Documents"
run() { { echo "V=26.6.2 OFF='${OFF:-}'"; cat "$t/in.sh"; echo "$1"; } > "$t/now.sh"; bash "$t/now.sh"; }
want() { grep -qxE "$1" "$t/out" || { echo "missing: $1"; cat "$t/out"; exit 1; }; }

: > "$t/jobs"; OFF="system/com.apple.tccd.system user/501/com.apple.tccd" run bare > "$t/out"; want "DONE bare"
[ "$(grep -c '^disable' "$t/jobs")" = 2 ]; grep -qx "disable system/com.apple.tccd.system" "$t/jobs"; grep -qx "disable user/501/com.apple.tccd" "$t/jobs"
: > "$t/jobs"; run bare > "$t/out"; want "DONE bare"; ! grep -q '^disable' "$t/jobs"; grep -q "defaults delete .*autoLoginUser" "$t/jobs"
: > "$t/jobs"; if OFF="system/com.apple.gone" run bare > "$t/out"; then exit 1; fi; want "FAIL .* has no job .*"; ! grep -q "DONE" "$t/out"

run count > "$t/out"; want "DONE count"
want "COUNT processes 3"; want "COUNT memory 301"; want "COUNT powerd 1"; want "COUNT tccd 0"
want "TRY commands good .*"; want "TRY user good .*"; want "TRY documents good .*"; want "TRY sandbox good .*"; want "TRY address good .*"
want "TRY image bad .*attach failed.*"; want "TRY network bad .*"; want "REPORT DumpPanic 2"
! grep -q "TRY build" "$t/out"
# a compiler that came with the disk is unpacked once and used by the later starts
mkdir "$t/ziglang"; printf '#!/bin/sh\n[ "$1" = cc ] || exit 1\nprintf "#!/bin/sh\\necho built\\n" > "$4"; chmod +x "$4"\n' > "$t/ziglang/zig"
(cd "$t" && python3 -m zipfile -c vm/compiler.zip ziglang); run bare > "$t/out"; want "DONE bare"; rm "$t/vm/compiler.zip"; run count > "$t/out"; want "TRY build good .*"
# UVM_LEAVE_OUT: one by one, several, all, nothing, and a name that isn't known
{ printf '#include <assert.h>\n#include <stdio.h>\n#include <string.h>\n'; sed '/^static NSString/,$d' full/without.h
  echo 'int main(void) { assert(!left_out(0) && !left_out("") && left_out("runningboardd") == 1 && left_out("tccd") == 2 && left_out("sandboxd") == 4 && left_out("powerd") == 8);
  assert(left_out("powerd, tccd") == 10 && left_out("all") == 15 && left_out("tccd,tccd") == 2 && left_out("tcc") == -1 && left_out("tccd,cfprefsd") == -1); return 0; }'; } > "$t/names.c"
${CC:-cc} -Wall -Wextra -o "$t/names" "$t/names.c"; "$t/names"
echo "starts without a window: jobs, counts and tries are right"
