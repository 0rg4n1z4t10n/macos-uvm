#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; D=/Applications/Xcode.app/Contents
while pgrep -f cmd-2.sh > /dev/null; do sleep 2; done
[ -d /tmp/rec/System ] || hdiutil attach -nobrowse -readonly -noverify -owners on -imagekey diskimage-class=CRawDiskImage -mountpoint /tmp/rec BaseSystem.cdr | tail -1
time python3 $T/services.py /tmp/rec coresim=/Library/Developer/PrivateFrameworks/CoreSimulator.framework xcode=$D/SharedFrameworks:$D/Frameworks:$D/Developer/usr
sudo dtrace -q -x bufsize=16m -x switchrate=5hz -n 'syscall::open:entry,syscall::open_nocancel:entry,syscall::openat:entry{printf("%s\t%s\n",execname,copyinstr(probefunc=="openat"?arg1:arg0))} proc:::exec-success{printf("EXEC\t%s\n",curpsinfo->pr_psargs)}' -o "$OUT/opens.txt" 2> dtrace.err &
sleep 8; launchctl list | awk '$1 != "-" {print $3}' | sort > jobs0; sudo launchctl list | awk '$1 != "-" {print $3}' | sort > sjobs0
cd app; time xcodebuild test -project Probe.xcodeproj -scheme Probe -destination "platform=iOS Simulator,name=iPhone 16,OS=18.5" -derivedDataPath dd-test CODE_SIGNING_ALLOWED=NO > ../test.log 2>&1; echo "rc $?"
grep -E "error:|Test Case|Test run|UVM-TEST|\*\* TEST|✔|✘|Testing failed" ../test.log | tail -40; cd ..
launchctl list | awk '$1 != "-" {print $3}' | sort > jobs1; sudo launchctl list | awk '$1 != "-" {print $3}' | sort > sjobs1
echo "== agents started by the test"; comm -13 jobs0 jobs1; echo "== daemons started by the test"; comm -13 sjobs0 sjobs1
sudo pkill dtrace; sleep 2; head -3 dtrace.err; wc -l opens.txt
python3 $T/trace.py /tmp/rec opens.txt
