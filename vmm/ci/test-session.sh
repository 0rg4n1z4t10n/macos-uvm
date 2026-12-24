#!/bin/bash
# Tests live.sh's way of going on after a lost Mac, and watch-session.sh, on Linux
# with stand-ins for macOS's tools and for GitHub. Takes under a minute.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d /tmp/session.XXXX); mkdir "$t/bin"; export FAKE=$t
fails=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
tool() { cat > "$t/bin/$1"; chmod +x "$t/bin/$1"; }
tool md5 <<< $'#!/bin/bash\nmd5sum | cut -d" " -f1'
tool stat <<< $'#!/bin/bash\nshift 2; exec /usr/bin/stat -c "%n %s %Y" "$@"'
for x in memory_pressure vm_stat sudo; do tool $x <<< $'#!/bin/bash\ntrue'; done
tool gh <<'E'
#!/bin/bash
case "$*" in
  *force-cancel*) echo "completed cancelled" > $FAKE/state ;;
  */rerun*) echo "in_progress " > $FAKE/state; echo again >> $FAKE/reruns ;;
  *jobs*) echo 1 ;;
  *"--jq .status") cut -d' ' -f1 $FAKE/state ;;
  *) cat $FAKE/state ;;
esac
E
export PATH=$t/bin:$PATH GIT_CONFIG_GLOBAL=$t/gitconfig
git config --global user.name t; git config --global user.email t@example.com
git config --global init.defaultBranch master; git config --global push.negotiate false
git config --global url."$t/origin.git".insteadOf https://x-access-token:tok@github.com/x/y
git config --global url."$t/origin.git/".insteadOf https://github.com/x/y
git init -q --bare "$t/origin.git"
git init -q "$t/repo"; mkdir -p "$t/repo/vmm/ci/check" "$t/repo/vmm/live" "$t/repo/vmm/hosts"
cp "$here"/live.sh "$here"/vm-down.sh "$t/repo/vmm/ci/"; cp "$here"/check/scripts.py "$t/repo/vmm/ci/check/"
printf '#!/bin/bash\necho HOST\n' > "$t/repo/vmm/hosts/whoami.sh"; chmod +x "$t/repo/vmm/hosts/whoami.sh"
cd "$t/repo" || exit 1
printf 'first=1\nsetup="001"\n' > vmm/ci/live-start
echo 'echo built > made; echo one' > vmm/live/001.sh
echo 'echo two' > vmm/live/002.sh
echo '[ -f "$FAKE/second" ] || sleep 100; cat made; echo three' > vmm/live/003.sh
echo stop > vmm/live/004.sh
git add -A; git commit -qm x; git remote add origin "$t/origin.git"; git push -q origin HEAD:refs/heads/b
session() {
  git clone -q -b b "$t/origin.git" "$t/$1"
  ( cd "$t/$1" && GITHUB_WORKSPACE=$t/$1 GITHUB_REF_NAME=b GITHUB_TOKEN=tok GITHUB_REPOSITORY=x/y GITHUB_RUN_ID=7 \
      GITHUB_RUN_ATTEMPT=$2 exec setsid timeout "$3" bash vmm/ci/live.sh ) > "$t/$1.out" 2>&1
}
logs() { git -C "$t/origin.git" show "vmm-logs/7-live:$1" 2> /dev/null; }

session mac1 1 26 &
wait_mac=$!
( cd /tmp && timeout 20 bash <<< "
  export LOG_URL=$t/origin.git GITHUB_REPOSITORY=x/y SILENT=3 STEP=1 RETRIES=1
  echo 'in_progress ' > $t/state; git --git-dir=$t/origin.git update-ref refs/heads/vmm-logs/9-t b
  $here/watch-session.sh 9 t" ) > "$t/watch.out" 2>&1
code=$?
ok "a silent session is started again, as often as allowed" '[ "$(cat $t/reruns)" = again ] && [ $code = 1 ]'
ok "and then given up" 'grep -q "last try" $t/watch.out'
wait $wait_mac
ok "the first Mac ran 1 and 2 and was cut off in 3" 'logs 002.log | grep -q "exit 0" && logs 003.log | grep -q "== 3" && ! logs 003.log | grep -q "exit"'
touch "$t/second"; session mac2 2 60
ok "the second Mac ran the setup script again" 'logs 001-again1.log | grep -q "^one"'
ok "went on with 3, which found what the setup made" 'logs 003.log | grep -q "^built" && logs 003.log | grep -q "^three"'
ok "kept the first Mac'\''s logs" 'logs 002.log | grep -q "^two" && logs 003-lost1.log | grep -q "== 3" && logs ready-1.txt | grep -q HOST'
ok "ran 2 only once" '! ls $t/mac2/out/cmd-2.sh 2> /dev/null'
[ $fails = 0 ] || { tail -20 "$t"/mac?.out "$t/watch.out"; exit 1; }
