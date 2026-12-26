# WebKit once more, with the service that brings an app its first event, for which recovery has the program and no job; then beside a window server.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics node playwright chrome || exit 1
have basics node playwright chrome
serve events apps basics node playwright chrome && { test_layer playwright "with apple events"; test_layer chrome "with apple events" | grep "^PASS\|^FAIL\|^DONE\|fault\|error:"; stop; }
serve windows windows basics node playwright chrome && { sleep 5; test_layer playwright "with windows"; test_layer chrome "with windows" | grep "^PASS\|^FAIL\|^DONE\|fault\|error:"; inside 'launchctl list | tr "\n" ";"'; stop; }
