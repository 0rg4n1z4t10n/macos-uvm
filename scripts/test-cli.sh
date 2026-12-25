#!/bin/bash
# The docker-style command line on any OS, with an empty store: flags parse, lists are empty, missing things are handled.
set -u
uvm=${UVM:-.build/debug/uvm}
export UVM_HOME=$(mktemp -d)
trap 'rm -rf "$UVM_HOME"' EXIT
fail=0
check() { if eval "$2" > /dev/null 2>&1; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
for flag in --env-file --workdir --interactive --publish --volume; do
  check "run --help lists $flag" '"$uvm" run --help | grep -q -- "$flag"'
done
for flag in --env-file --detach --interactive; do
  check "exec --help lists $flag" '"$uvm" exec --help | grep -q -- "$flag"'
done
check "logs --help lists --follow and --tail" '"$uvm" logs --help | grep -q -- --follow && "$uvm" logs --help | grep -q -- --tail'
check "stop takes -t" '"$uvm" stop --help | grep -q -- "-t, --timeout"'
check "ps -q is empty" '[ -z "$("$uvm" ps -q)" ]'
check "ps -aq is empty" '[ -z "$("$uvm" ps -aq)" ]'
check "images -q is empty" '[ -z "$("$uvm" images -q)" ]'
check "rmi -f ignores a missing image" '"$uvm" rmi -f local/nothing:1'
check "rmi without -f refuses a missing image" '! "$uvm" rmi local/nothing:1'
check "wait on a missing instance fails" '! "$uvm" wait nothing'
check "kill on a missing instance fails" '! "$uvm" kill nothing'
check "logs --tail refuses a bad count" '! "$uvm" logs --tail -3 nothing'
check "run -dt is refused" '! "$uvm" run -d -t local/x:1 -- true'
for flag in --backend --agent-timeout --stop-timeout; do
  check "start --help lists $flag" '"$uvm" start --help | grep -q -- "$flag"'
done
check "restart takes -t" '"$uvm" restart --help | grep -q -- "-t, --timeout"'
check "cp --help mentions folders" '"$uvm" cp --help | grep -q -- "folders"'
check "start on a missing instance is not found" '"$uvm" start nothing; [ $? -eq 3 ]'
check "restart on a missing instance is not found" '"$uvm" restart nothing; [ $? -eq 3 ]'
mkdir -p "$UVM_HOME/instances/stopped1"
echo '{"arch":"arm64"}' > "$UVM_HOME/instances/stopped1/config.json"
echo '{"name":"stopped1","image":"local/x:1","created":"2026-01-01T00:00:00Z","ephemeral":false,"shares":[],"backend":"none-here","exitCode":3}' \
  > "$UVM_HOME/instances/stopped1/instance.json"
check "ps -aq lists a stopped instance" '[ "$("$uvm" ps -aq)" = stopped1 ]'
check "start refuses a backend that isn't here, before booting" '"$uvm" start stopped1 2>&1 | grep -q "backend none-here (have"; [ ! -e "$UVM_HOME/instances/stopped1/ready" ]'
check "start --backend overrides the instance's backend" '"$uvm" start --backend other stopped1 2>&1 | grep -q "backend other (have"'
check "restart of a stopped instance goes to start" '"$uvm" restart stopped1 2>&1 | grep -q "backend none-here (have"'
check "cp of a folder needs a running instance" '"$uvm" cp "$UVM_HOME" stopped1:/tmp/x 2>&1 | grep -q "not running"'
check "port of a stopped instance fails" '"$uvm" port stopped1 2>&1 | grep -q "not running"'
check "ps has a PORTS column" '"$uvm" ps | grep -q "PORTS"'
check "run -p refuses UDP before pulling" '"$uvm" run -p 53:53/udp example.invalid/x:1; [ $? -eq 2 ]'
check "run --boot-arg refuses uvm's own arguments before pulling" '"$uvm" run --boot-arg uvm.layers=9 example.invalid/x:1 2>&1 | grep -q "uvm sets the uvm"'
check "run --boot-arg refuses quotes before pulling" '"$uvm" run --boot-arg "a\"b" example.invalid/x:1; [ $? -eq 2 ]'
exit $fail
