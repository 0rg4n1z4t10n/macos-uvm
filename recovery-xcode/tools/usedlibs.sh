#!/bin/bash
# Which libraries of the shared cache do Xcode's programs load, and how big is a cache with only those?
#
# usedlibs.sh static OUT            no program is run: the 333 libraries of xcode-libs.txt that Recovery lacks, all of
#                                   Recovery's own, and what they link to; prints the size
# usedlibs.sh mac OUT               build app/ for iPhone and for the Simulator and run its unit tests on this Mac (UI tests
#                                   too with UITEST=1), record what is loaded, print the size. SIM=ID: the Simulator to use
# usedlibs.sh record DIR COMMAND... record COMMAND and Xcode's services meanwhile, on a Mac or in the VM: DIR/dyld.log
#                                   (dyld's own list), DIR/vmmap.log for programs that dyld won't list for
# usedlibs.sh keep DIR...           from recordings: DIR/keep.txt and which programs were seen
# usedlibs.sh slim OUT DIR...       the smaller cache, in OUT/slim, for those recordings and Recovery's own services
# mac and record stop the Simulators that run, so that their services start again with dyld's list switched on.
# Env: CACHE (default: this Mac's x86_64h cache), RECOVERY (Recovery's root, default mnt), COPY= only sizes, no copy.
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd)
EVERY='^ *[0-9]+ (/uvm/|/Applications/Xcode|/Library/Developer/PrivateFrameworks/|/usr/bin/|/usr/libexec/|/System/Library/)|Xcode[^/]*\.app/|CoreSimulator'
NOT='\.simruntime/|CoreSimulator/(Volumes|Devices)/|/data/Containers/'
NAMES='xcodebuild|actool|ibtool|AssetCatalog|Interface ?Builder|IBAgent|SWBBuildService|XCBBuildService|xcrun|simctl|CoreSim|Sim[A-Z][A-Za-z]*|simdiskimaged|testmanagerd|xctest|swift-|swiftc|clang|/ld$|libtool|codesign|DTServiceHub|MTLCompiler|metal'

vmmapped() { # DIR PID
  local v=(vmmap -w "$2")
  [ "$(id -u)" = 0 ] || ! sudo -n true 2> /dev/null || v=(sudo -n "${v[@]}")
  "${v[@]}" 2> /dev/null | awk '/^__TEXT/' | grep -oE '/(System|usr/lib)/.*' | sed "s/^/$2	/" >> "$1/vmmap.log"
}
watch_programs() { # DIR
  local dir=$1 pid age name n=0
  while :; do
    ps -axo pid=,comm= | grep -E "$EVERY" | grep -vE "$NOT" | grep -E "$NAMES" > "$dir/now"
    while read -r pid name; do
      age=$(awk -v p="$pid" '$1 == p {print $2}' "$dir/seen")
      [ -n "$age" ] || { echo "$pid $n" >> "$dir/seen"; printf '%s\t%s\n' "$pid" "$name" >> "$dir/programs.tsv"; continue; }
      case $((n - age)) in 1|10|40|150) ;; *) continue ;; esac
      grep -q "^dyld\[$pid\]" "$dir/dyld.log" || vmmapped "$dir" "$pid" < /dev/null
    done < "$dir/now"
    n=$((n + 1)); sleep 2
  done
}
record() { # DIR COMMAND...
  local dir rc w v; mkdir -p "$1"; dir=$(cd "$1" && pwd); shift
  : >> "$dir/dyld.log"; : >> "$dir/vmmap.log"; : >> "$dir/programs.tsv"; : > "$dir/seen"; chmod 666 "$dir/dyld.log"
  launchctl setenv DYLD_PRINT_LIBRARIES 1 2> /dev/null; launchctl setenv DYLD_PRINT_TO_FILE "$dir/dyld.log" 2> /dev/null
  pkill -f CoreSimulatorService
  watch_programs "$dir" & w=$!
  DYLD_PRINT_LIBRARIES=1 DYLD_PRINT_TO_FILE="$dir/dyld.log" "$@"; rc=$?
  { kill $w; wait $w; } 2> /dev/null
  for v in DYLD_PRINT_LIBRARIES DYLD_PRINT_TO_FILE; do launchctl unsetenv $v 2> /dev/null; done
  pkill -f CoreSimulatorService
  rm -f "$dir/now" "$dir/seen"
  echo "recorded: rc $rc, $(wc -l < "$dir/dyld.log") lines of dyld's, $(wc -l < "$dir/vmmap.log") of vmmap's"
  return $rc
}
keep() { # DIR...
  local dir
  for dir in "$@"; do
    { grep -aE '^dyld\[' "$dir/dyld.log" | grep -aoE '/(System|usr/lib)/.*'; cut -f2 "$dir/vmmap.log"; } | sort -u > "$dir/keep.txt"
    { printf '0\tnobody\n'; sed -nE 's/^dyld\[([0-9]+)\].*/\1	dyld/p' "$dir/dyld.log" | sort -u; cut -f1 "$dir/vmmap.log" | sort -u | sed 's/$/	vmmap/'; } |
      awk -F'\t' 'FNR == NR {how[$1] = $2; next} {n = split($2, p, "/"); c[p[n] "\t" (($1 in how) ? how[$1] : "NOT RECORDED")]++}
        END {for (k in c) print c[k] "\t" k}' - "$dir/programs.tsv" | sort -t "$(printf '\t')" -k3,3 -k2,2 > "$dir/coverage.tsv"
    echo "$dir: $(wc -l < "$dir/keep.txt") paths; programs (count, name, recorded by):"; cat "$dir/coverage.tsv"
  done
}
cache() {
  local d=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; [ -d "$d" ] || d=/System/Library/dyld
  echo "${CACHE:-$d/dyld_shared_cache_x86_64h}"
}
slim() { # OUT KEEP_FILE...
  local out=$1 r=${RECOVERY:-mnt} copy=(); shift
  local maps=("$r"/System/Library/dyld/dyld_shared_cache_x86_64*.map)
  [ -f "${maps[0]}" ] || { echo "no Recovery at $r: run recovery.sh first, or set RECOVERY" >&2; return 1; }
  [ -z "${COPY-1}" ] || copy=(--copy)
  python3 "$T/slimcache.py" "$(cache)" "${maps[@]}" "$@" -o "$out/slim" --root "$r" --root / ${copy[@]+"${copy[@]}"} | tee "$out/size.txt"
}
builds() { # OUT
  local out=$1 dev x id; dev=${DEVELOPER_DIR:-$(xcode-select -p)}; export DEVELOPER_DIR=$dev
  id=${SIM:-$("$dev/usr/bin/simctl" list devices available | grep -oE 'iPhone .*[0-9A-F-]{36}' | grep -oE '[0-9A-F-]{36}' | head -1)}
  x=("$dev/usr/bin/xcodebuild" -project "$out/app/Probe.xcodeproj" -scheme Probe -derivedDataPath "$out/dd" CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO)
  "${x[@]}" -configuration Release -destination generic/platform=iOS build > "$out/device.log" 2>&1; echo "iPhone build: rc $?"
  "${x[@]}" -destination "platform=iOS Simulator,id=$id" build-for-testing > "$out/sim.log" 2>&1; echo "Simulator build: rc $?"
  "${x[@]}" -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -only-testing:ProbeTests test-without-building > "$out/test.log" 2>&1; echo "unit tests: rc $?"
  [ -z "${UITEST:-}" ] || { "${x[@]}" -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -only-testing:ProbeUITests test-without-building > "$out/uitest.log" 2>&1; echo "UI tests: rc $?"; }
  "$dev/usr/bin/simctl" shutdown "$id" 2> /dev/null
}
what=${1:-}; [ $# -gt 1 ] && shift || { sed -n '2,/^set /s/^# \{0,1\}//p' "$0"; exit 64; }
case $what in
  static) mkdir -p "$1"; slim "$1" "$T/../xcode-libs.txt" ;;
  mac)
    mkdir -p "$1"; out=$(cd "$1" && pwd); rm -rf "$out/app"; cp -R "$T/../app" "$out/app"
    record "$out/rec" "$T/usedlibs.sh" builds "$out"; keep "$out/rec"; slim "$out" "$out/rec/keep.txt" ;;
  builds) builds "$1" ;;
  record) record "$@" ;;
  keep) keep "$@" ;;
  slim)
    out=$1; shift; mkdir -p "$out"; files=(); for d in "$@"; do files+=("$d/keep.txt"); done
    slim "$out" "${files[@]}" ;;
  *) echo "usedlibs.sh: $what?" >&2; exit 64 ;;
esac
