# Who ends Firefox: the message "sending signal 9 and force exiting process" comes from a call that gives a reason. The library shows whether Firefox makes it itself.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics firefox || exit 1
have basics firefox
cc -dynamiclib -w -arch x86_64 -mmacosx-version-min=13.0 -o trace.dylib "$L/mac/probe/trace.c" && codesign -f -s - trace.dylib || exit 1
serve ff apps basics firefox || exit 1
uc put trace.dylib /Volumes/uvmwork/trace.dylib
inside 'mkdir -p f; echo "<h1>42</h1>" > page.html; rm -f t.txt; TRACE=$PWD/t.txt DYLD_INSERT_LIBRARIES=/Volumes/uvmwork/trace.dylib $W 60 firefox --headless --no-remote --profile $PWD/f --screenshot $PWD/a.png file://$PWD/page.html; echo "status $?"; ls -la a.png; cat t.txt | head -120; dmesg | grep -v AMFI | tail -5 | cut -c1-300; launchctl list | tr "\n" ";"' 170
stop
