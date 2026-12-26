#!/bin/bash
# mac-trial.sh: on an Intel Mac with uvm's PKG made of all patches here, what Linux can't show: that a VM starts from all of a macOS (15.8.5, and 13.0's
# command line tools) as it does from recovery, what works in it that recovery lacks, and that UVM_VMM_FRESH_PANIC starts on the versions it is new for.
set -uo pipefail
bad=0; dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
check() { if [ "$1" = 0 ]; then echo "PASS: $2"; else echo "FAIL: $2"; bad=1; fi; }
room() { df -g / | awk 'NR == 2 {print $4 " GB free"}'; }
image() { # NAME FROM
  local t=$SECONDS code; mkdir -p "$dir/$1"
  printf 'from: %s\ncpus: 4\nmemory: 4GiB\ndisk: 64MiB\nlayer: { path: [bin] }\nprovision:\n  - run: mkdir -p bin && echo made > bin/made\n' "$2" > "$dir/$1/uvm.yaml"
  uvm build -t "local/$1" "$dir/$1" > "$dir/log" 2>&1; code=$?
  [ $code = 0 ] || tail -12 "$dir/log"
  check $code "$2: build ($((SECONDS - t)) s, $(room))"; return $code
}
start() { # IMAGE: one start, its times
  uvm run --rm --timing "local/$1" -- /usr/bin/true > "$dir/out" 2>&1; local code=$?
  echo "$1: exit $code: $(tr '\n' ' ' < "$dir/out" | cut -c1-600)"; return $code
}
sw_vers; uvm --version; room

if image recovery recovery:15.8.5 && image whole macos:15.8.5; then
  du -sh "$HOME/Library/Application Support/macos-uvm/cache/macos/"* 2> /dev/null
  good=0; for n in 1 2 3 4 5; do
    [ $((n % 2)) = 1 ] && order="recovery whole" || order="whole recovery"
    for i in $order; do start $i && [ $i = whole ] && good=$((good + 1)); done
  done
  [ $good = 5 ]; check $? "15.8.5 with all its files: $good of 5 starts"
  uvm run -d --name all local/whole > /dev/null 2>&1; check $? "15.8.5 with all its files: run -d"
  inside() { # WANTED COMMAND...
    local want=$1 out; shift
    out=$(perl -e 'alarm 60; exec @ARGV' uvm exec all -- "$@" 2>&1); echo "$*: exit $?: $(head -c 300 <<< "$out" | tr '\n' ' ')"; [[ $out =~ $want ]]; check $? "in the VM: $*"
  }
  inside '15\.8\.5' /usr/bin/sw_vers
  inside '^5\.' /bin/zsh -c 'echo $ZSH_VERSION'
  inside '^3$' /usr/bin/osascript -e '1 + 2'
  inside '^2$' /usr/bin/sqlite3 :memory: 'select 1 + 1'
  inside 'v5\.' /usr/bin/perl -v
  inside '^ruby' /usr/bin/ruby -v
  inside 'valid on disk' /usr/bin/codesign -vv /bin/ls
  inside '^[23]' /usr/bin/curl -s -o /dev/null -w '%{http_code}' --max-time 20 https://www.apple.com
  uvm rm -f all > /dev/null 2>&1
fi
for i in whole recovery; do uvm rmi "local/$i" > /dev/null 2>&1; done
rm -rf "$HOME/Library/Application Support/macos-uvm/cache/"{macos,host}
if image tools macos:13.0/small; then start tools; check $? "13.0's command line tools: a start"; uvm rmi local/tools > /dev/null 2>&1; fi
rm -rf "$HOME/Library/Application Support/macos-uvm/cache/"{macos,host}

for v in 26.7.5 15.0 14.8.10 13.0 12.7.6; do
  image "v$v" "recovery:$v" || continue
  good=0; for n in 1 2 3; do UVM_VMM_FRESH_PANIC=1 start "v$v" && good=$((good + 1)); done
  [ $good = 3 ]; check $? "$v with UVM_VMM_FRESH_PANIC=1: $good of 3 starts"
  uvm rmi "local/v$v" > /dev/null 2>&1
done
exit $bad
