#!/bin/bash
# The docker-style command line on any OS, with an empty store: flags parse, lists are empty, missing things are handled.
set -u
uvm=${UVM:-.build/debug/uvm}
export UVM_HOME=$(mktemp -d)
trap 'rm -rf "$UVM_HOME"' EXIT
fail=0
check() { if eval "$2" > /dev/null 2>&1; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
for flag in --env-file --workdir --interactive; do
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
exit $fail
