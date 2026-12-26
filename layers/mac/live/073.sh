# WebKit once more, with the service that brings an app its first event; then Chrome's and WebKit's tests beside a window server.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare
python3 - "$S/services" <<'P'
import json, sys
for name, more in (("apps", ["com.apple.coreservices.appleevents"]), ("windows", ["com.apple.powerd", "com.apple.runningboardd"])):
    p = "%s/%s.json" % (sys.argv[1], name); r = json.load(open(p)); r["jobs"] += [j for j in more if j not in r["jobs"]]; json.dump(r, open(p, "w"))
P
serve events apps basics node playwright chrome && { test_layer playwright "with apple events"; test_layer chrome "with apple events" | grep "^PASS\|^FAIL\|^DONE\|fault\|error:"; stop; }
serve windows windows basics node playwright chrome && { sleep 5; test_layer playwright "with windows"; test_layer chrome "with windows" | grep "^PASS\|^FAIL\|^DONE\|fault\|error:"; inside 'launchctl list | tr "\n" ";"'; stop; }
