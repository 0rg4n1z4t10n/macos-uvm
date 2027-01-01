#!/bin/bash
# tests.sh VERSION[-BUILD] recovery|full RESULTS_DIR: starts an Intel macOS 10.7 to 10.15 in our VM on this Apple silicon Mac, opens each app that it brings, does a small job in some, ends it, and adds a
# line for each to RESULTS_DIR/results.jsonl; pictures/ and logs/ there have what failed. Nobody has to press anything. Exit 0: all passed; 1: something failed; 2: it couldn't begin, a line says why.
# Everything that it gets from Apple or makes lies under UVM_TESTS_CACHE (default tests-cache beside this file); what it made goes at the end, UVM_TESTS_KEEP=1 keeps it.
# UVM_TESTS_KEEP_GB (16): what stays free on the disk; besides that a recovery takes 6 GB for a while, all of 10.7 to 10.12 25 GB, of 10.13 and later 36 GB.
# UVM_TESTS_DEBUG: a folder that gets the whole log of each start and a picture of each app. UVM_TESTS_ONLY: names of apps, a | between them. KEYS (~/smc-keys): the file with the two values of an Intel Mac's SMC, without which these versions show no window.
set -u; unset BASH_ENV ENV
here=$(cd "$(dirname "$0")" && pwd) name=${1:-} system=${2:-} to=${3:-}
[[ $name =~ ^10\.[0-9]+(\.[0-9]+)?(-[0-9A-Za-z]+)?$ && ($system = recovery || $system = full) && -n $to ]] || { sed -n '2,8s/^# //p' "$0"; exit 2; }
mkdir -p "$to/pictures" "$to/logs" && to=$(cd "$to" && pwd) || exit 2
cache=${UVM_TESTS_CACHE:-$here/tests-cache}; mkdir -p "$cache/intel" "$cache/downloads" && cache=$(cd "$cache" && pwd) || exit 2
number=${name%-*} build=; [ "$number" = "$name" ] || build=${name#*-}
work=$cache/intel version=$name uuid=5a6b7c8d-0123-4567-89ab-cdef01234567 id=00112233445566778899aabbccddeeff
export VERSION=$name TMPDIR=$work/tmp KEYS=${KEYS:-$HOME/smc-keys}

say() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*"; }
gb_free() { df -k "$cache" | awk 'END { print int($4 / 1048576) }'; }
collect() { perl "$here/collect" "$to" "$number" "${build:-$(cat "$work/results/build" 2> /dev/null)}" "$system" "$@"; }
cannot() { collect start needs "$1" ${2:+"$2"}; say "$name $system: $1"; exit 2; }

place() { # the folder in which functions.sh works: our programs, results/ and apple/
  local f
  rm -rf "$work/results" "$work/guest" "$work/tmp"; mkdir -p "$work/results" "$work/guest" "$work/tmp" "$work/apple"
  for f in "$here"/*; do [ -d "$f" ] || ln -sf "$f" "$work/${f##*/}"; done
  for f in "$here"/guest/*; do ln -sf "$f" "$work/guest/${f##*/}"; done
  cd "$work" && . ./functions.sh || exit 2
  chmod +x "$here"/{uvm-vmm-core,recovery,agent,payload,ts,watch,fetch.sh} 2> /dev/null
}

part() { dd of="$1" bs=1048576 seek="$2" conv=notrunc 2> /dev/null; }
orders_disk() { # a new results/orders.img: orders.sh, uvm-apps, jobs, done and only
  rm -f results/orders.img
  part results/orders.img 0 < "$here/orders.sh"
  case $version in 10.[789] | 10.[789][.-]* | 10.1[0-2]*) part results/orders.img 1 < guest/uvm-apps-old ;; *) part results/orders.img 1 < guest/uvm-apps ;; esac
  part results/orders.img 2 < "$here/jobs.txt"
  part results/orders.img 3 < results/done
  part results/orders.img 4 < results/only
  echo "${UVM_TESTS_DEBUG:+-hold}" | part results/orders.img 5
  dd if=/dev/zero of=results/orders.img bs=1 count=1 seek=$((8 * 1048576 - 1)) conv=notrunc 2> /dev/null
}

cpu() { # the processor of a Mac of its time: a kernel panics on one that it doesn't know, up to 10.7.4 on an Ivy Bridge
  case $version in 10.7 | 10.7-* | 10.7.[0-4]*) export UVM_VMM_CPU_MODEL=206a7 ;; *) export UVM_VMM_CPU_MODEL=306a9 ;; esac
}

# One start that does what orders_disk says, with its lines in results/NAME.txt. 10.13 and later: by our agent, a job of Apple's launchd; before, by a job that looks for the disk itself.
begin() { # NAME SECONDS FOLDER_OF_THE_KERNEL DISK OPTIONS...
  local start=$1 seconds=$2 from=$3 disk=$4 agent= more= line=() n; shift 4
  mkdir -p results/failed/$start; with_screen results/screen > /dev/null
  export TS=./watch WATCH_PICTURES=results/screen WATCH_FAILED=results/failed/$start UVM_VMM_FIXED_ADDRESSES=1
  case $version in
    10.[789] | 10.[789][.-]* | 10.1[0-2]*) cpu; export UVM_VMM_ACPI_PLUGIN=0 ;;
    *)
      # 10.14 waits for good at its end for somebody who holds on to the disk's top folder: the VM says who.
      case $version in 10.14*) export UVM_VMM_ROOT=1 ;; esac
      case $version in 10.13*) more=,com.apple.iokit.IOBluetoothFamily,com.apple.driver.ACPI_SMC_PlatformPlugin ;; esac
      case $version in 10.13.[23]*) more+=,com.apple.driver.pmtelemetry ;; esac
      export UVM_VMM_NOT_LOADED=com.apple.nke.applicationfirewall$more
      rm -rf results/line; ./agent make results/line; line=(-W -s "5,ahci-hd,results/line/line.img")
      ./agent run results/line "$seconds" "guest/${STEPS:-orders}" > "results/steps-$start.txt" 2>&1 & agent=$! ;;
  esac
  UVM_VMM_ENGINE_KEPT=results/$start.kept UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 vm "$start" "$seconds" 'UVM-ORDERS answers' 4 4096 ${line[@]+"${line[@]}"} -s "3,ahci-hd,$disk" "${screen_options[@]}" "$@" \
    -s 31,lpc -l com1,stdio -f "kcboot,$from/boot.kc,$(cat "$from/boot-uuid"),serial=3 debug=0x8 keepsyms=1${agent:+ uvm.line=disk}" > /dev/null
  if [ -n "$agent" ]; then
    for ((n = 0; n < 20; n++)); do kill -0 $agent 2> /dev/null || break; sleep 0.25; done
    kill $agent 2> /dev/null; wait $agent 2> /dev/null; rm -rf results/line
  fi
  unset TS WATCH_PICTURES WATCH_FAILED UVM_VMM_ACPI_PLUGIN UVM_VMM_FIXED_ADDRESSES UVM_VMM_SMC_KEYS UVM_VMM_NVRAM UVM_VMM_ROOT
}

recovery_ready() {
  case $version in
    10.[789] | 10.[789][.-]* | 10.1[0-2]*)
      cpu
      : > guest/none
      base && made_base terminal old-terminal.sh var-in-memory none none none uvm-no-sound uvm-show || return
      made=apple/$version/terminal.img ;;
    *) base && window_base small || return
      made=apple/$version/small.img ;;
  esac
  from=apple/$version
}

whole() {
  case $version in
    10.[789] | 10.[789][.-]* | 10.1[0-2]*) base && old_full_base ;;
    10.1[45]*) apple_disk ;;
    *) base && full_base ;;
  esac
}

system_disk() { # SCRIPT: a new results/orders-system.img with it, system-out.sh, our agent and our hand, and results/out.img, where system-out.sh puts the kernel and the disk's name
  rm -f results/orders-system.img results/out.img
  cat "$here/$1" "$here/system-out.sh" | part results/orders-system.img 0
  part results/orders-system.img 1 < guest/uvm-init; part results/orders-system.img 2 < guest/uvm-hand
  dd if=/dev/zero of=results/orders-system.img bs=1 count=1 seek=$((4 * 1048576 - 1)) conv=notrunc 2> /dev/null
  printf 'UVM-SYSTEM %501s' '' > results/out.img; dd if=/dev/zero of=results/out.img bs=1 count=1 seek=$((96 * 1048576 - 1)) conv=notrunc 2> /dev/null
}

system_files() { # DISK FOLDER: boot.kc, kernel and boot-uuid of the system on DISK
  local word id bytes
  case $version in 10.1[45]*) ;; *) ./recovery system "$1" "$2"; return ;; esac
  read -r word id bytes < <(head -c 512 results/out.img | tr -d '\000')
  [[ $id =~ ^[0-9A-F-]{36}$ && $bytes =~ ^[0-9]+$ ]] || return
  dd if=results/out.img bs=1048576 skip=1 2> /dev/null | head -c "$bytes" > results/packed
  ./recovery kernel results/packed "$2/boot.kc" && ./recovery plain results/packed "$2/kernel" && rm results/packed && printf %s "$id" > "$2/boot-uuid"
}

# What Apple's app holds beside the big package goes behind the script on its disk, a list of names, places and sizes in the fourth MB. The package is a disk as it is, and
# the list says where the big image in it begins.
shared_files() { # FOLDER with all.pkg and shared
  local file n=4 size
  size=$(wc -c < "$1/all.pkg"); perl -e 'truncate $ARGV[0], ($ARGV[1] + 511) & ~511 or die' "$1/all.pkg" "$size"
  echo "InstallESD.dmg $(./recovery image "$1/all.pkg")" > results/shared
  for file in "$1"/shared/*; do
    size=$(($(wc -c < "$file")))
    echo "${file##*/} $n $size" >> results/shared
    part results/orders-system.img "$n" < "$file"; n=$((n + (size + 1048575) / 1048576))
  done
  part results/orders-system.img 3 < results/shared
  dd if=/dev/zero of=results/orders-system.img bs=1 count=1 seek=$(((n + 1) * 1048576 - 1)) conv=notrunc 2> /dev/null
  grep -q '^InstallInfo.plist ' results/shared && grep -q '^InstallESD.dmg [0-9]* [0-9]*$' results/shared
}

# All of 10.14 or 10.15 on APFS: Apple's own installer does it all, in the recovery of that release.
apple_disk() {
  local to=apple/$version/full made= from= disks=()
  [ -s "$to/boot-uuid" ] && [ -e "$to/apfs" ] && return
  recovery_ready || return
  if [ ! -e "$to/installed" ] || [ ! -s "$to/new.img" ]; then
    rm -rf "${to:?}"; mkdir -p "$to"
    ./fetch.sh "$version" "$to/all.pkg" full && ./fetch.sh "$version" "$to/shared" rest || return
    perl ./newdisk.pl "$to/new.img" 134217728 && perl -e 'open my $f, "+>:raw", $ARGV[0] or die; print $f "UVM-SPARE"; truncate $f, 12 << 30 or die' "$to/spare.img" || return
    system_disk install.sh; shared_files "$to" || return
    disks=(-s "9,ahci-hd,$to/all.pkg" -s "6,ahci-hd,$to/spare.img")
  else system_disk install.sh; fi
  copy "$made" results/window.img
  WATCH_QUIET=1500 begin install 7200 "$from" results/window.img -s 8,ahci-hd,results/orders-system.img ${disks[@]+"${disks[@]}"} -s 10,ahci-hd,results/out.img -s 7,ahci-hd,"$to/new.img"
  if grep -q 'The OS Install was successful' results/install.txt; then touch "$to/installed"; rm -rf "$to/spare.img" "$to/shared" "$to/all.pkg"; fi
  grep -q 'UVM-INSTALL made' results/install.txt && touch "$to/apfs" && system_files "$to/new.img" "$to" && mv "$to/new.img" "$to/disk.img" && rm "$to/installed"
}

# A release of which Apple has no installer, but an update: the system it belongs on, a copy of it, and the update put on that by Apple's installer in the recovery below it.
updated() { # BASE ADDRESS...
  local to=apple/$name/full below=$1 made= from= n=0 disks=() address; shift
  [ -s "$to/boot-uuid" ] && return
  export VERSION=$below; version=$below
  whole && recovery_ready || return
  mkdir -p "$to"
  for address; do
    n=$((n + 1)); say "$name full: $below is there, now the update ${address##*/}"
    [ -s "$to/update-$n.img" ] || { get "$address" "$to/update.dmg" && ./recovery disk "$to/update.dmg" "$to/update.part" && rm "$to/update.dmg" && mv "$to/update.part" "$to/update-$n.img"; } || return
    disks+=(-s "$((8 + n)),ahci-hd,$to/update-$n.img")
  done
  copy "apple/$below/full/disk.img" "$to/new.img"; copy "$made" results/window.img
  system_disk update.sh
  WATCH_QUIET=1500 begin update 7200 "$from" results/window.img -s 8,ahci-hd,results/orders-system.img "${disks[@]}" $(case $version in (10.1[45]*) echo "-s 6,ahci-hd,results/out.img" ;; esac) -s 7,ahci-hd,"$to/new.img"
  grep -q 'UVM-UPDATE made' results/update.txt && system_files "$to/new.img" "$to" && mv "$to/new.img" "$to/disk.img" && rm "$to"/update-*.img || return
  [ -n "${UVM_TESTS_KEEP:-}" ] || rm -rf "apple/$below/full"
  export VERSION=$name; version=$name
}
get() { curl -fsS --connect-timeout 20 --retry 10 --retry-all-errors -C - -o "$2" "https://updates.cdn-apple.com/$1" || { echo "fetch.sh: $1 didn't come"; return 1; }; }

full_ready() {
  local plan
  plan=$(collect updates "$UVM_ADDRESSES")
  if [ -n "$plan" ]; then updated $plan || return; else whole || return; fi
  from=apple/$version/full made=apple/$version/full/disk.img
  copy "$made" results/window.img
  say "$name full: its files are there, now the first log-in"
  case $version in
    10.[789] | 10.[789][.-]* | 10.1[0-2]*) begin first 600 "$from" results/window.img; grep -q 'UVM-USER made' results/first.txt ;;
    *) sed -E '/kernel-disk|kextcache|UVM-KERNEL/d' guest/full-first > guest/user; STEPS=user begin first 600 "$from" results/window.img; grep -q '^AGENT-END 0 ' results/steps-first.txt ;;
  esac
}

main() {
  local need below why made= from= try=0 n left tail d
  place
  case $system$number in recovery*) need=6 ;; full10.[789].* | full10.1[0-2].*) need=25 ;; *) need=36 ;; esac
  below=; [ "$system" = recovery ] || below=$(collect updates "$here/releases-intel.json"); below=${below%% *}
  [ -z "$below" ] || need=$((need + 4))
  [ -z "$below" ] || [ ! -s "apple/$below/full/boot-uuid" ] || need=14
  [ -s "apple/$version/full/boot-uuid" ] || [ -e "apple/$version/full/installed" ] && need=6
  keep=${UVM_TESTS_KEEP_GB:-16}
  # What an earlier test left that was ended from outside, and then the oldest downloads, make room first.
  [ -n "${UVM_TESTS_KEEP:-}" ] || for d in apple/*; do case ${d#apple/} in "$version" | "$name" | "${below:-$name}" | "*") ;; *) rm -rf "${d:?}" ;; esac; done
  room $((need + keep))
  [ "$(gb_free)" -ge $((need + keep)) ] || cannot "needs $need GB on the Mac's disk besides the $keep GB that stay free, $(gb_free) GB are free"
  [ -s "$KEYS" ] || cannot "no file with the two values of an Intel Mac's SMC"
  export ROOM=$need UVM_DOWNLOADS=$cache/downloads UVM_ADDRESSES=$here/releases-intel.json
  why=$(collect offered "$UVM_ADDRESSES") || cannot "$why"
  : > results/done; : > results/only
  [ -z "${UVM_TESTS_ONLY:-}" ] || tr '|' '\n' <<< "$UVM_TESTS_ONLY" > results/only
  echo 'for d in 1 2 3 4 5 6 7 8 9 0; do [ "$(dd if=/dev/disk$d bs=512 count=1 2> /dev/null | head -c 12)" = "#UVM-ORDERS " ] || continue; dd if=/dev/disk$d bs=1048576 count=1 2> /dev/null | tr -d "\000" > /private/var/tmp/orders; /bin/sh /private/var/tmp/orders $d; break; done' > guest/orders
  say "$name $system: getting it from Apple and making its disk"
  ${system}_ready > results/making.txt 2>&1 || { tail=$(collect why results/*.txt); tail -n 400 $(ls -t results/*.txt) > results/failed-making 2>&1; cannot "${tail:-its disk could not be made}" results/failed-making; }
  [ "$system" = full ] || copy "$made" results/window.img
  # A start that ends in the middle is followed by another for the apps that are left, as long as each gets further.
  while [ $try -lt 12 ]; do
    try=$((try + 1))
    say "$name $system: start $try$([ $try = 1 ] || echo ", $(wc -l < results/done | tr -d ' ') apps tested")"
    orders_disk
    begin "test-$try" $([ "$system" = full ] && echo 9000 || echo 4500) "$from" results/window.img -s 8,ahci-hd,results/orders.img
    n=$(wc -l < results/done); collect next results/done results/test-*.txt && break
    [ "$(wc -l < results/done)" -gt "$n" ] || [ $try = 1 ] || break
  done
  if collect again results/only results/test-*.txt; then
    say "$name $system: $(wc -l < results/only | tr -d ' ') failed, a second try"
    : > results/done
    for try in 1 2 3 4; do
      orders_disk; begin "again-$try" 3600 "$from" results/window.img -s 8,ahci-hd,results/orders.img
      collect next results/done results/again-*.txt && break
    done
  fi
  collect results results/failed results/test-*.txt results/again-*.txt; left=$?
  return $left
}

room() { # GB: takes the downloads away that nobody used for the longest time, until so much is free
  local f
  while [ "$(gb_free)" -lt "$1" ]; do f=$(ls -tu "$cache/downloads" | tail -1); [ -n "$f" ] && rm -f "$cache/downloads/${f:?}" || break; done
}

tidy() {
  [ -z "${UVM_TESTS_DEBUG:-}" ] || { mkdir -p "$UVM_TESTS_DEBUG" && cp "$work"/results/*.txt "$UVM_TESTS_DEBUG/"; for p in "$work"/results/failed/*/*.ppm; do [ ! -s "$p" ] || sips -s format jpeg -s formatOptions 55 --resampleWidth 1000 "$p" --out "$UVM_TESTS_DEBUG/$(basename "${p%/*}")-$(basename "$p" .ppm).jpg" > /dev/null 2>&1; done; }
  cd "$here" || return
  [ -n "${UVM_TESTS_KEEP:-}" ] && { rm -rf "$work/results" "$work/tmp"; return; }
  rm -rf "${work:?}"
  room $((${UVM_TESTS_KEEP_GB:-16} + 10))
}

lines() { cat "$to/results.jsonl" 2> /dev/null | wc -l; }
before=$(lines); set -m; main & child=$!; set +m
trap 'trap "" TERM INT; kill -TERM -$child 2> /dev/null; sleep 4; kill -KILL -$child 2> /dev/null; tidy; say "$name $system: stopped"; exit 2' TERM INT
wait $child; code=$?
[ "$(lines)" -gt "$before" ] || { collect start needs 'the test ended without a result'; code=2; }
tidy
say "$name $system: ends, $code"
exit $code
