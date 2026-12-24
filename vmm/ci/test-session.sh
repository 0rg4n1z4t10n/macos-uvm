#!/bin/bash
# Tests how each live.sh goes on after a lost Mac, and watch-session.sh, on Linux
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
  *jobs*) cat $FAKE/steps ;;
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

echo 'in_progress ' > "$t/state"; echo "Scripts from x" > "$t/steps"
git init -q "$t/quiet"; git -C "$t/quiet" commit -q --allow-empty -m x; git -C "$t/quiet" push -q "$t/origin.git" HEAD:refs/heads/vmm-logs/9-t
( cd /tmp && LOG_URL=$t/origin.git GITHUB_REPOSITORY=x/y SILENT=3 STEP=1 RETRIES=1 timeout 20 "$here/watch-session.sh" 9 t ) > "$t/watch.out" 2>&1
code=$?
ok "a silent session is started again, as often as allowed" '[ "$(cat $t/reruns)" = again ] && [ $code = 1 ]'
ok "and then given up" 'grep -q "last try" $t/watch.out'

over() { # STATE STEPS: how often a run that ended this way is started again
  mkdir "$t/over"; echo "$1" > "$t/over/state"; printf "$2" > "$t/over/steps"
  ( cd /tmp && FAKE=$t/over GITHUB_REPOSITORY=x/y STEP=1 timeout 4 "$here/watch-session.sh" 8 t ) > /dev/null 2>&1
  cat "$t/over/reruns" 2> /dev/null | wc -l; rm -r "$t/over"
}
ok "a run that never got a Mac is started again" '[ "$(over "completed failure" "Set up job\\n(no machine)\\n")" = 1 ]'
ok "one that ran its session isn't, whatever became of the spare" '[ "$(over "completed failure" "Scripts from x\\n(no machine)\\n")" = 0 ]'
ok "nor is one that failed or was cancelled" '[ "$(over "completed failure" "Set up job\\n")$(over "completed cancelled" "(no machine)\\n")" = 00 ]'

session() {
  git clone -q -b "$name" "$t/origin.git" "$w/$1"; git -C "$w/$1" checkout -q "$first"
  ( cd "$w/$1" && GITHUB_WORKSPACE=$w/$1 GITHUB_REF_NAME=$name GITHUB_TOKEN=tok GITHUB_REPOSITORY=x/y GITHUB_RUN_ID=7 \
      GITHUB_RUN_ATTEMPT=$2 VMM=$w/$1/vmm exec setsid timeout "$3" bash "$live" ) > "$w/$1.out" 2>&1
}
logs() { git -C "$t/origin.git" show "vmm-logs/7-$name:$1" 2> /dev/null; }

going_on() ( # NAME LIVE.SH START-FILE SCRIPTS-FOLDER
  name=$1 live=$2 w=$t/$1 fails=0; export FAKE=$w
  mkdir -p "$w/repo"; cd "$w/repo" || exit 1; git init -q
  mkdir -p vmm/ci/check vmm/hosts "$(dirname "$2")" "$4"
  cp "$here/../../$2" "$2"; cp "$here"/check/scripts.py vmm/ci/check/
  printf '#!/bin/bash\n' > vmm/ci/vm-down.sh; printf '#!/bin/bash\necho HOST\n' > vmm/hosts/whoami.sh; chmod +x vmm/ci/vm-down.sh vmm/hosts/whoami.sh
  printf 'first=1\nsetup="001"\n' > "$3"
  git add -A; git commit -qm start; first=$(git rev-parse HEAD)
  echo 'echo built > made; echo one; sleep 6' > "$4/001.sh"
  printf '#now\necho two\n' > "$4/002.sh"
  echo '[ -f "$FAKE/second" ] || sleep 100; cat made; echo three' > "$4/003.sh"
  printf '#now\ncat log/004-lost*.log; echo four\n' > "$4/004.sh"
  echo 'if true; then echo five' > "$4/005.sh"
  echo stop > "$4/006.sh"
  git add -A; git commit -qm x; git remote add origin "$t/origin.git"; git push -q origin "HEAD:refs/heads/$name"
  session mac1 1 30
  ok "$name: the first Mac ran 1 and 2, was cut off in 3, with 4 beside it" 'logs 001.log | grep -q "exit 0" && logs 003.log | grep -q "== 3" && ! logs 003.log | grep -q "exit" && logs 004.log | grep -q "^four"'
  touch "$w/second"; session mac2 2 60
  ok "$name: the second Mac ran the setup script again" 'logs 001-again1.log | grep -q "^one"'
  ok "$name: went on with 3, which found what the setup made" 'logs 003.log | grep -q "^built" && logs 003.log | grep -q "^three"'
  ok "$name: kept the first Mac's logs" 'logs 002.log | grep -q "^two" && logs 003-lost1.log | grep -q "== 3" && logs ready-1.txt | grep -q "ready at"'
  ok "$name: 4 saw what became of its first try" '[ "$(logs 004.log | grep -c "^four")" = 2 ]'
  ok "$name: reported the syntax error in 5 and went on" 'logs 005.log | grep -q "not run" && grep -q "stopped by script 6" $w/mac2.out'
  ok "$name: ran 2 only once" '! ls $w/mac2/out/cmd-2.sh 2> /dev/null'
  [ $fails = 0 ] || tail -20 "$w"/mac?.out
  exit $fails
)
pids=()
while read -r name live start folder; do
  grep -qs GITHUB_RUN_ATTEMPT "$here/../../$live" || continue
  going_on "$name" "$live" "$start" "$folder" > "$t/$name.txt" 2>&1 &
  pids+=($!)
done <<'E'
live vmm/ci/live.sh vmm/ci/live-start vmm/live
xcode recovery-xcode/ci/live.sh recovery-xcode/ci/start recovery-xcode/live
runner runner/recovery/ci/live.sh runner/recovery/ci/start runner/recovery/live
E
for p in ${pids[@]+"${pids[@]}"}; do wait "$p" || fails=$((fails + 1)); done
cat "$t"/{live,xcode,runner}.txt 2> /dev/null
[ $fails = 0 ] || { tail -20 "$t/watch.out"; exit 1; }
