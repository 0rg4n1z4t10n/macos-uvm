#!/bin/bash
# Tests how each live.sh goes on after a lost Mac, on Linux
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
export PATH=$t/bin:$PATH GIT_CONFIG_GLOBAL=$t/gitconfig
git config --global user.name t; git config --global user.email t@example.com
git config --global init.defaultBranch master; git config --global push.negotiate false
git config --global url."$t/origin.git".insteadOf https://x-access-token:tok@github.com/x/y
git config --global url."$t/origin.git/".insteadOf https://github.com/x/y
git init -q --bare "$t/origin.git"

session() {
  git clone -q -b "$name" "$t/origin.git" "$w/$1"; git -C "$w/$1" checkout -q "$first"
  ( cd "$w/$1" && GITHUB_WORKSPACE=$w/$1 GITHUB_REF_NAME=$name GITHUB_TOKEN=tok GITHUB_REPOSITORY=x/y GITHUB_RUN_ID=$run \
      GITHUB_RUN_ATTEMPT=$2 VMM=$w/$1/vmm exec setsid timeout "$3" bash "$live" ) > "$w/$1.out" 2>&1
}
logs() { git -C "$t/origin.git" show "vmm-logs/$run-$kind:$1" 2> /dev/null; }

going_on() ( # NAME LIVE.SH START-FILE SCRIPTS-FOLDER
  name=$1 kind=$1 run=7 live=$2 w=$t/$1 fails=0; export FAKE=$w
  mkdir -p "$w/repo"; cd "$w/repo" || exit 1; git init -q
  mkdir -p vmm/ci/check vmm/hosts "$(dirname "$2")" "$4"
  cp "$here/../../$2" "$2"; cp "$here"/check/scripts.py vmm/ci/check/; cp "$here"/starts.sh vmm/ci/; cp "$here"/../hosts/starts.py vmm/hosts/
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
  [ $fails = 0 ] || tail -n 20 "$w"/mac?.out
  exit $fails
)
worn_out() ( # NAME LIVE.SH START-FILE SCRIPTS-FOLDER: goes on with a new Mac after its share of VMs
  name=worn-$1 kind=$1 run=8$1 live=$2 w=$t/worn-$1 fails=0; export FAKE=$w
  mkdir -p "$w/repo"; cd "$w/repo" || exit 1; git init -q
  mkdir -p vmm/ci/check vmm/hosts "$(dirname "$2")" "$4"
  cp "$here/../../$2" "$2"; cp "$here"/check/scripts.py vmm/ci/check/; cp "$here"/starts.sh vmm/ci/; cp "$here"/../hosts/starts.py vmm/hosts/
  printf '#!/bin/bash\n' > vmm/ci/vm-down.sh; printf '#!/bin/bash\necho HOST\n' > vmm/hosts/whoami.sh; chmod +x vmm/ci/vm-down.sh vmm/hosts/whoami.sh
  printf 'first=1\n' > "$3"
  git add -A; git commit -qm start; first=$(git rev-parse HEAD)
  printf '#!/bin/bash\nsleep 1.5\n' > uvm-vmm-core; chmod +x uvm-vmm-core
  vms() { echo "for i in \$(seq $1); do bash \"\$GITHUB_WORKSPACE/uvm-vmm-core\"; done; echo $2"; }
  { echo '#starts 2'; vms 2 one; } > "$4/001.sh"
  { echo '#starts 2'; vms 2 two; } > "$4/002.sh"
  { echo; vms 2 "" ; echo 'sleep 6; echo three'; } > "$4/003.sh"
  vms 6 four > "$4/004.sh"
  echo './hvbench mem' > "$4/005.sh"
  printf '#starts 9\necho six\n' > "$4/006.sh"
  echo 'echo seven # not hvbench' > "$4/007.sh"
  echo stop > "$4/008.sh"
  git add -A; git commit -qm x; git remote add origin "$t/origin.git"; git push -q origin "HEAD:refs/heads/$name"
  export STARTS_MAX=3
  next() { git -C "$t/origin.git" rev-parse -q --verify "vmm-logs/next-$run-$1" > /dev/null; }
  session mac1 1 60
  ok "$name: 2 waits for a new Mac, as 1 has used two of three" 'logs 001.log | grep -q "^one" && ! logs 002.log | grep -q two && next 1'
  ok "$name: counted the VMs" '[ "$(logs starts.txt | wc -l)" = 2 ]'
  session mac2 2 60
  ok "$name: 3 was cut off and is to begin anew" 'logs 002.log | grep -q "^two" && logs 003-cut2.log | grep -q "cut off" && ! logs 003.log | grep -q == && next 2 && ! next 1'
  session mac3 3 60
  ok "$name: 3 ran on a Mac of its own" 'logs 003.log | grep -q "^three" && next 3'
  session mac4 4 60
  ok "$name: 4 is too long for any Mac and ends" 'logs 004.log | grep -q "split it" && ! logs 004.log | grep -q "^four" && next 4'
  session mac5 5 60
  ok "$name: 5 and 6 are refused, 7 runs, and the session ends without a new Mac" 'logs 005.log | grep -q "not run" && logs 006.log | grep -q "split it" && logs 007.log | grep -q "^seven" && ! next 5 && grep -q "stopped by script 8" $w/mac5.out'
  [ $fails = 0 ] || tail -n 20 "$w"/mac?.out
  exit $fails
)
pids=() worn=()
while read -r name live start folder; do
  grep -qs GITHUB_RUN_ATTEMPT "$here/../../$live" || continue
  going_on "$name" "$live" "$start" "$folder" > "$t/$name.txt" 2>&1 &
  pids+=($!)
  grep -q starts_begin "$here/../../$live" || continue
  worn+=("$name $live $start $folder")
done <<'E'
live vmm/ci/live.sh vmm/ci/live-start vmm/live
xcode recovery-xcode/ci/live.sh recovery-xcode/ci/start recovery-xcode/live
runner runner/recovery/ci/live.sh runner/recovery/ci/start runner/recovery/live
E
( # One after the other: each counts all VMs of the machine.
  for w in ${worn[@]+"${worn[@]}"}; do
    read -r name live start folder <<< "$w"
    worn_out "$name" "$live" "$start" "$folder" > "$t/$name-worn.txt" 2>&1 || exit 1
  done ) &
pids+=($!)
for p in ${pids[@]+"${pids[@]}"}; do wait "$p" || fails=$((fails + 1)); done
cat "$t"/{live,xcode,runner}{,-worn}.txt 2> /dev/null
[ $fails = 0 ]
