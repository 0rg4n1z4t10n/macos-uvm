#!/bin/bash
# What repack.sh, clearfree.sh and mkrecovery.sh do when a mount fails or only says that it worked, with made-up disks in place of the Mac's. Runs on Linux.
set -euo pipefail
here=$(cd "$(dirname "$0")/../recovery" && pwd) t=$(mktemp -d); trap 'rm -rf "$t" /tmp/uvm-pack-from /tmp/uvm-pack-to' EXIT
mkdir -p "$t/bin"; export T=$t PATH=$t/bin:$PATH
stub() { { echo '#!/bin/bash'; cat; } > "$t/bin/$1"; chmod +x "$t/bin/$1"; }
stub sudo <<< 'exec "$@"'
stub sleep <<< ':'
stub asr <<< ':'
stub bless <<< ':'
stub hdiutil <<< '[ "$1" != attach ] || case ${!#} in *.src) echo /dev/disk4 ;; *) echo /dev/disk5 ;; esac'
stub diskutil <<< 'case "$1 $2" in "info -plist") echo "UUID-$3" ;; "apfs list") echo "Sealed: No" ;; "unmount force") echo "$3" >> "$T/freed" ;; esac'
stub plutil <<< 'cat'
stub python3 <<< 'printf "%s\tmacOS Base System\n%s\tPreboot\n" "${2}s1" "${2}s2" | sed s,/dev/,,'
stub ditto <<< 'cp -R "$1" "$2"'
stub umount <<< 'for d in "$@"; do grep -qxF "$d" "$T/mounted" && sed -i "\\,^$d\$,d" "$T/mounted" && rm -rf "${d:?}"/*; done; true'
stub stat <<< 'grep -qxF "$3" "$T/mounted" && echo 7 || echo 1'
stub mount <<'S'
echo "$*" >> "$T/calls"
if [[ "${!#}" = ${BAD:-none} ]]; then
  n=$(($(cat "$T/tries" 2> /dev/null || echo 0) + 1)); echo $n > "$T/tries"
  [ $n -gt "$TIMES" ] || { [ "$HOW" = says ] && { echo "mount: failed" >&2; exit 1; }; exit 0; }
fi
echo "${!#}" >> "$T/mounted"
case ${!#} in */uvm-pack-from/pre) mkdir -p "${!#}/${EMPTY:-UUID-disk4s1}/System/Library/CoreServices" ;; esac
S
run() { # CODE WORDS TITLE COMMAND...
  local code=$1 words=$2 title=$3 rc=0; shift 3
  : > "$t/mounted"; rm -f "$t/tries" "$t/calls" "$t/freed"
  "$@" > "$t/out" 2>&1 || rc=$?
  [ $rc = "$code" ] && grep -qF "$words" "$t/out" || { echo "$title: exit $rc, not $code, or it doesn't say \"$words\""; cat "$t/out"; exit 1; }
  [ ! -s "$t/mounted" ] || { echo "$title: still mounted: $(cat "$t/mounted")"; exit 1; }
}
echo disk > "$t/a.cdr"
repack() { run "$1" "$2" "$3" env "${@:4}" "$here/repack.sh" "$t/a.cdr" "$t/b.cdr" 1; }
repack 0 "repack: Preboot copied" "all is well"
[ "$(wc -l < "$t/calls")" = 4 ] || { echo "four mounts are enough"; exit 1; }
for folder in from/sys from/pre to/sys to/pre; do
  for how in silent says; do
    repack 0 "repack: Preboot copied" "$folder fails once, $how" BAD="*/uvm-pack-$folder" TIMES=1 HOW=$how
    [ "$(wc -l < "$t/calls")" = 5 ] || { echo "$folder isn't tried again"; exit 1; }
    repack 1 "could not be mounted on /tmp/uvm-pack-$folder, tried twice" "$folder fails twice, $how" BAD="*/uvm-pack-$folder" TIMES=2 HOW=$how
  done
done
repack 1 "has no folder for its system UUID-disk4s1" "Preboot without the system" EMPTY=other
run 1 "could not be mounted" "clearfree.sh writes nothing without its disk" env BAD='*' TIMES=2 HOW=silent "$here/clearfree.sh" "$t/a.cdr"
run 1 "tried twice" "mkrecovery.sh stops with repack.sh" env BAD='*/uvm-pack-from/pre' TIMES=2 HOW=silent UNCOMPRESS=x INSPECT=0 "$here/mkrecovery.sh" "$t/a.cdr" "$t/c.cdr" "$t/facts"
! grep -q "cp:" "$t/out" && [ ! -e "$t/c.cdr" ] || { echo "mkrecovery.sh went on without the larger disk"; cat "$t/out"; exit 1; }
run 1 "mkrecovery.sh: /dev/disk5s1 could not be mounted" "mkrecovery.sh's own mount" env BAD='*/uvm-rsys' TIMES=2 HOW=silent INSPECT=0 "$here/mkrecovery.sh" "$t/a.cdr" "$t/c.cdr" "$t/facts"
echo "mounts: ok"
