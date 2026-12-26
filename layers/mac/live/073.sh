# 1 and 2 of 12 VM starts: the browsers with the services for apps, now with the one that brings an app its first event. Firefox without its crash reporter.
#starts 2
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics node playwright firefox chrome || exit 1
have basics node playwright firefox chrome
serve events apps basics node playwright firefox chrome || exit 1
test_layer playwright "with apps"
MOZ_CRASHREPORTER_DISABLE=1 test_layer firefox "without its crash reporter"
test_layer chrome "with apps" | grep "^PASS\|^FAIL\|^DONE\|fault\|error:"
inside 'for i in 1 2 3; do chrome --headless=new --no-sandbox --disable-gpu --no-first-run --user-data-dir=$PWD/p$i --screenshot=$PWD/a$i.png file:///System/Library/CoreServices/SystemVersion.plist > c.txt 2>&1; echo "chrome $i: status $? $(ls -l a$i.png 2>&1 | cut -c1-90)"; done; dmesg | grep "killed\]" | tail -3; launchctl list | tr "\n" ";"'
stop
summary
