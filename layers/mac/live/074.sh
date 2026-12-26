# 3: the same beside a window server.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics node playwright firefox chrome || exit 1
have basics node playwright firefox chrome
serve windows windows basics node playwright firefox chrome || exit 1
sleep 5
test_layer playwright "with windows"
test_layer chrome "with windows" | grep "^PASS\|^FAIL\|^DONE\|fault\|error:"
MOZ_CRASHREPORTER_DISABLE=1 test_layer firefox "with windows"
inside 'for i in 1 2 3; do chrome --headless=new --no-sandbox --disable-gpu --no-first-run --user-data-dir=$PWD/p$i --screenshot=$PWD/a$i.png file:///System/Library/CoreServices/SystemVersion.plist > c.txt 2>&1; echo "chrome $i: status $? $(ls -l a$i.png 2>&1 | cut -c1-90)"; done; ps -axo rss,command | sort -rn | head -12 | cut -c1-120; launchctl list | tr "\n" ";"'
stop
summary
