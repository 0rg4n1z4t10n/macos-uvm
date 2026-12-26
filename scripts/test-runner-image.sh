#!/bin/bash
# A runner image (examples/$EXAMPLE, default runner-recovery) with the installed PKG on an Intel Mac: build it, list what a push uploads,
# with PUSH=1 push it to REF and pull it back into an empty store, then what uvm-runner relies on: the job's one-time
# config at /Volumes/uvm-runner, read-only; --boot-arg in the kernel's arguments; each VM writing to its own copy of the
# layer; uvm-run.sh doing nothing without a config; no copy of the config left on the Mac.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
PUSH=${PUSH:-0}
[ "$PUSH" = 1 ] && REF=${REF:?set REF to a registry reference}
EXAMPLE=${EXAMPLE:-runner-recovery}
img=local/$EXAMPLE
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
secs() { python3 -c 'import time; print(round(time.time() - '"$1"', 1))'; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

uvm --version
# The build's VM downloads GitHub's runner and a runner VM reaches GitHub: both through gvproxy (NET=user), as the user.
export NET=user

# First, in about a minute once the base is there: a plain recovery VM's network. Stop at once if it fails. SKIP_NET=1: not.
if [ "${SKIP_NET:-0}" != 1 ]; then
mkdir "$work/net"; printf 'from: recovery\ndisk: 256MiB\n' > "$work/net/uvm.yaml"
port=$((20000 + RANDOM % 20000)); : > "$work/reached"
python3 - "$port" "$work/reached" <<'PY' &
import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", int(sys.argv[1]))); s.listen(8)
while True:
    c, a = s.accept(); open(sys.argv[2], "a").write("from %s to %s\n" % (a[0], c.getsockname()[0])); c.close()
PY
listener=$!
mac=$(ipconfig getifaddr en0 2> /dev/null || ipconfig getifaddr en1 2> /dev/null || echo 192.0.2.2)
s=$(python3 -c 'import time; print(time.time())')
{ uvm build -t local/net-check "$work/net" && uvm run --rm local/net-check -- /bin/sh -c \
  "echo addr \$(ipconfig getifaddr en0 2> /dev/null); curl -s -m 15 -o /dev/null -w 'github %{http_code}\n' http://github.com/
   curl -s -m 5 http://$mac:$port/ > /dev/null && echo reached-the-mac || echo mac-refused
   curl -s -m 5 http://192.168.127.254:$port/ > /dev/null && echo reached-the-host || echo host-refused"; } > "$work/net.txt" 2>&1
kill $listener 2> /dev/null
tail -8 "$work/net.txt"
check "a recovery VM on NET=user is on gvproxy's network ($(secs "$s") s with the base)" 'grep -qE "^addr 192\.168\.127\.|^github 30[178]$" "$work/net.txt"'
grep -q "^addr 192.168.127." "$work/net.txt" || echo "INFO: no address from ipconfig in the VM, though GitHub answered"
check "it reaches github.com by name" 'grep -qE "^github 30[178]$" "$work/net.txt"'
check "it can't reach the Mac's own address ($mac)" 'grep -q "^mac-refused$" "$work/net.txt" && ! grep -q "to $mac" "$work/reached"'
check "it can't reach the Mac through gvproxy's 192.168.127.254" 'grep -q "^host-refused$" "$work/net.txt" && ! grep -q "to 127.0.0.1" "$work/reached"'
[ $fail = 0 ] || exit 1
# Start time with gvproxy's card against no network card, three runs each: `uvm run` to the first command's answer.
for n in user none user none user none; do
  t=$(python3 -c 'import time; print(time.time())')
  if [ $n = user ]; then uvm run --rm local/net-check -- /usr/bin/true > /dev/null 2>&1; else NET= uvm run --rm local/net-check -- /usr/bin/true > /dev/null 2>&1; fi
  echo "$n $(secs "$t")" >> "$work/starts"
done
echo "INFO: start with NET=user: $(awk '$1=="user"{printf "%s s ", $2}' "$work/starts"); without a network card: $(awk '$1=="none"{printf "%s s ", $2}' "$work/starts")"
uvm rmi local/net-check > /dev/null 2>&1
fi

s=$(python3 -c 'import time; print(time.time())')
uvm build -t "$img" "${EXAMPLES:-$here/examples}/$EXAMPLE" > "$work/build.log" 2>&1; st=$?
tail -15 "$work/build.log"
check "the runner image builds ($(secs "$s") s)" '[ $st = 0 ]'
[ $st = 0 ] || exit 1
uvm push --dry-run "$img" > "$work/dry.txt" 2>&1; st=$?
grep -E "^(base|services|layer files|disk )" "$work/dry.txt"
[ -z "${FILE_LIST:-}" ] || cp "$work/dry.txt" "$FILE_LIST"
check "push --dry-run accepts it" '[ $st = 0 ]'
grep "^  /" "$work/dry.txt" | grep -vE "^  /(actions-runner|tools|licenses|uvm-tool-cache)/|^  /(jobs|jobs\.d/[^ ]+|uvm-layer\.json|[a-z-]+\.sh) \(" | sed 's/^/INFO: also in the layer:/' | head -20
check "nothing in the layer looks like Apple's" '! grep -E "^  /(System|usr|Library)/|dyld_shared_cache|\.framework/" "$work/dry.txt" | grep -q .'
# The runner's files in the layer are those of GitHub's archive, checked here on the Mac against the release's SHA-256
# (the build VM may have no SHA-256 tool).
ver=$(sed -n 's/^.*layer: actions runner \([0-9.]*\)$/\1/p' "$work/build.log" | head -n1)
api=$(curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "https://api.github.com/repos/actions/runner/releases/tags/v$ver" | sed 's/\\u003e/>/g')
want=$(printf '%s' "$api" | grep -o 'BEGIN SHA osx-x64 -->[0-9a-f]\{64\}' | head -n1 | sed 's/.*-->//')
mkdir "$work/runner" && curl -fsSL -o "$work/runner.tgz" "https://github.com/actions/runner/releases/download/v$ver/actions-runner-osx-x64-$ver.tar.gz"
check "the runner's archive $ver matches the release's SHA-256 (on the Mac)" '[ -n "$want" ] && [ "$(shasum -a 256 "$work/runner.tgz" | cut -c1-64)" = "$want" ]'
tar -xzf "$work/runner.tgz" -C "$work/runner"
(cd "$work/runner" && find . -type f -print0 | xargs -0 shasum -a 256) | while read -r h f; do echo "  /actions-runner/${f#./} ${h:0:12}"; done | sort > "$work/runner.want"
sed -n 's|^\(  /actions-runner/.*\) ([0-9]* bytes, sha256 \([0-9a-f]*\))$|\1 \2|p' "$work/dry.txt" | sort > "$work/runner.got"
check "every file of the archive is in the layer, unchanged ($(wc -l < "$work/runner.want" | tr -d ' ') files)" '[ -s "$work/runner.want" ] && [ -z "$(comm -23 "$work/runner.want" "$work/runner.got")" ]'
check "the layer has the runner's, .NET's and Node's licences" \
  'for f in actions-runner dotnet-runtime dotnet-runtime-third-party-notices node; do grep -q "^  /licenses/$f.txt " "$work/dry.txt" || exit 1; done'

if [ "$PUSH" = 1 ]; then
  s=$(python3 -c 'import time; print(time.time())')
  uvm push "$img" "$REF" > "$work/push.log" 2>&1; st=$?; tail -3 "$work/push.log"
  check "push to the registry ($(secs "$s") s)" '[ $st = 0 ]'
  export UVM_HOME="$work/store"
  s=$(python3 -c 'import time; print(time.time())')
  uvm pull "$REF" > "$work/pull.log" 2>&1; st=$?; tail -3 "$work/pull.log"
  check "pull into an empty store, base and services made here ($(secs "$s") s)" '[ $st = 0 ]'
  img=$REF
fi

job=$work/job; mkdir -m 700 "$job"; echo "uvm-test-config-$$" > "$job/jitconfig"; chmod 600 "$job/jitconfig"
s=$(python3 -c 'import time; print(time.time())')
uvm run --rm -v "$job:uvm-runner:ro" --boot-arg uvm_test_arg=1 "$img" -- /bin/sh -c \
  'cat /Volumes/uvm-runner/jitconfig; sysctl -n kern.bootargs; touch /Volumes/uvm-runner/x 2> /dev/null && echo share-writable || echo share-read-only
   echo one > /Volumes/actions-runner/written-by-the-first-vm && echo layer-writable' > "$work/one.txt" 2>&1; st=$?
cat "$work/one.txt"
check "a VM runs with the job's folder and a boot argument ($(secs "$s") s)" '[ $st = 0 ]'
check "the job's config is at /Volumes/uvm-runner" 'grep -q "^uvm-test-config-$$$" "$work/one.txt"'
check "the VM can't write there" 'grep -q "^share-read-only$" "$work/one.txt"'
check "--boot-arg is in the kernel's arguments" 'grep -q "uvm_test_arg=1" "$work/one.txt"'
check "the VM writes to its layer" 'grep -q "^layer-writable$" "$work/one.txt"'
check "no copy of the config is left on the Mac" '! ls /tmp/uvm-$(id -u)/*/share-* > /dev/null 2>&1'
uvm run --rm "$img" -- /bin/sh -c 'grep -rIlE "gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|BEGIN [A-Z ]*PRIVATE KEY|x-access-token:" /Volumes/actions-runner 2> /dev/null | sed "s/^/secret-like: /"; ls /Volumes/actions-runner/uvm-tool-cache/node 2> /dev/null | sed "s/^/node-in-cache: /"; echo scanned' > "$work/scan.txt" 2>&1
grep -v "^scanned$" "$work/scan.txt" | head -20
check "nothing in the layer looks like a token or a private key" 'grep -q "^scanned$" "$work/scan.txt" && ! grep -q "^secret-like:" "$work/scan.txt"'
[ "$EXAMPLE" != runner-recovery-node ] || check "Node is in the layer's tool cache" 'grep -q "^node-in-cache: " "$work/scan.txt"'
uvm run --rm "$img" -- /bin/sh -c 'cat /Volumes/actions-runner/written-by-the-first-vm 2> /dev/null || echo own-copy' > "$work/two.txt" 2>&1
cat "$work/two.txt"
check "the next VM has its own copy of the layer" 'grep -q "^own-copy$" "$work/two.txt"'
mkdir -m 700 "$work/empty"
uvm run --rm -v "$work/empty:uvm-runner:ro" "$img" -- /Volumes/actions-runner/uvm-run.sh > "$work/none.txt" 2>&1; st=$?
cat "$work/none.txt"
check "uvm-run.sh without a config does nothing" '[ $st = 0 ] && grep -q "no runner config" "$work/none.txt"'
exit $fail
