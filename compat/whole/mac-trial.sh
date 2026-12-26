#!/bin/bash
# mac-trial.sh full|versions: on an Intel Mac with uvm made of all patches here, what Linux can't show. At most 12 VMs, as GitHub's Macs go silent after more;
# what matters most comes first. An image without provision: starts no VM when it is built.
#   full      15.8.5 with all of its files (from: macos:) beside its recovery system: what works in it, and four starts each in turns; then 13.0's command line tools
#   versions  UVM_VMM_FRESH_PANIC on the versions it is new for, and 10.9 and 10.13 with their settings from vmm/toggles/toggles.tsv
set -uo pipefail
bad=0 vms=0 dir=$(mktemp -d) t0=$SECONDS; trap 'rm -rf "$dir"' EXIT
cache="$HOME/Library/Application Support/macos-uvm/cache"
check() { if [ "$1" = 0 ]; then echo "PASS: $2"; else echo "FAIL: $2"; bad=1; fi; }
room() { df -g / | awk 'NR == 2 {print $4 " GB free"}'; }
vm() { [ $vms -lt 12 ] || { echo "no 13th VM on this Mac"; exit 1; }; vms=$((vms + 1)); echo "-- VM $vms, $((SECONDS - t0)) s: $*"; }
limited() { perl -e 'alarm shift; exec @ARGV' "$@"; }
image() { # NAME FROM
  local t=$SECONDS code; mkdir -p "$dir/$1"
  printf 'from: %s\ncpus: 4\nmemory: 4GiB\ndisk: 64MiB\n' "$2" > "$dir/$1/uvm.yaml"
  limited 1500 uvm build -t "local/$1" "$dir/$1" > "$dir/log" 2>&1; code=$?
  [ $code = 0 ] || tail -15 "$dir/log"
  check $code "$2: build ($((SECONDS - t)) s, $(room))"; return $code
}
start() { # IMAGE: one VM, its times
  vm "$1"; limited 120 uvm run --rm --timing "local/$1" -- /usr/bin/true > "$dir/out" 2>&1; local code=$?
  echo "$1: exit $code: $(tr '\n' ' ' < "$dir/out" | cut -c1-600)"; return $code
}
inside() { # VM WANTED COMMAND...
  local vm=$1 want=$2 out code; shift 2
  out=$(limited 60 uvm exec "$vm" -- "$@" 2>&1); code=$?; echo "$*: exit $code: $(head -c 300 <<< "$out" | tr '\n' ' ')"; [[ $out =~ $want ]]; check $? "$vm: $*"
}

full() {
  image whole macos:15.8.5 || return
  du -sh "$cache/macos/"* 2> /dev/null | sed 's/\t.*cache/ /'
  vm "whole, for its commands"; limited 120 uvm run -d --name all local/whole > "$dir/out" 2>&1; check $? "15.8.5 with all its files starts" || tail -20 "$dir/out"
  inside all '15\.8\.5' /usr/bin/sw_vers
  inside all '^5\.' /bin/zsh -c 'echo $ZSH_VERSION'
  inside all '^3$' /usr/bin/osascript -e '1 + 2'
  inside all '^2$' /usr/bin/sqlite3 :memory: 'select 1 + 1'
  inside all 'v5\.' /usr/bin/perl -v
  inside all '^ruby' /usr/bin/ruby -v
  inside all 'ttc' /bin/sh -c 'ls /System/Library/Fonts/ヒ*'
  inside all 'valid on disk' /usr/bin/codesign -vv /bin/ls
  inside all '^[23]' /usr/bin/curl -s -o /dev/null -w '%{http_code}' --max-time 20 https://www.apple.com
  uvm rm -f all > /dev/null 2>&1
  image recovery recovery:15.8.5 || return
  local good=0 n i order
  for n in 1 2 3 4; do
    [ $((n % 2)) = 1 ] && order="recovery whole" || order="whole recovery"
    for i in $order; do start $i && [ $i = whole ] && good=$((good + 1)); done
  done
  [ $good = 4 ]; check $? "15.8.5 with all its files: $good of 4 more starts"
  for i in whole recovery; do uvm rmi "local/$i" > /dev/null 2>&1; done
  rm -rf "$cache/macos" "$cache/host"
  if image tools macos:13.0/small; then start tools; check $? "13.0's command line tools start"; fi
}

versions() {
  local v out new="26.7.5 13.0 15.0 14.8.10 12.7.6"
  for v in $new 10.13.6 10.9.5; do image "v$v" "recovery:$v"; done
  one() { # VERSION [PANIC]
    vm "$1"; [ -z "${2:-}" ] || export UVM_VMM_FRESH_PANIC=1
    limited 120 uvm run -d --name one "local/v$1" > "$dir/out" 2>&1 && out=$(limited 60 uvm exec one -- cat /System/Library/CoreServices/SystemVersion.plist | grep -o ">$1<")
    [ "$out" = ">$1<" ]; check $? "$1${2:+ with UVM_VMM_FRESH_PANIC=1}: starts and answers"
    cat /tmp/uvm-*/*/vmm.err 2> /dev/null | grep -i "panic buffer" | head -1; unset UVM_VMM_FRESH_PANIC; out=
    uvm rm -f one > /dev/null 2>&1
  }
  for v in $new; do one $v panic; done
  for v in 10.13.6 10.9.5; do one $v; done
  for v in $new; do one $v panic; done
}

sw_vers; uvm --version; room
"$1"; echo "$vms VMs, $((SECONDS - t0)) s"; exit $bad
