#!/bin/bash
# pkg-check.sh first|second REF: the installed PKG with macOS versions other than this Mac's own. `first` builds images with a layer on 13.0, 10.13 and
# 26.7.5, uses them (run, exec, cp, stop, start) and pushes the first two as REF-13.0 and REF-10.13; `second`, on another Mac, pulls and runs them.
# The layers hold only our own files. Registry credentials as in scripts/test-recovery.sh (GITHUB_TOKEN).
set -uo pipefail
bad=0; dir=$(mktemp -d); ref=$2
check() { if [ "$1" = 0 ]; then echo "PASS: $2"; else echo "FAIL: $2"; bad=1; fi; }
version='s/.*<key>ProductBuildVersion<\/key>[^<]*<string>\([^<]*\).*<key>ProductVersion<\/key>[^<]*<string>\([^<]*\).*/\2 \1/p'
macos() { tr -d '\n\t' | LC_ALL=C sed -n "$version"; }
sw_vers; uvm --version
uvm recovery ls > "$dir/ls"; check $? "uvm recovery ls: $(($(wc -l < "$dir/ls") - 1)) versions"

try() { # IMAGE VERSION BUILD: what an image is used for
  local image=$1 want="$2 $3" t name=try out code
  t=$SECONDS; out=$(uvm run --rm "$image" -- cat /System/Library/CoreServices/SystemVersion.plist 2> "$dir/err" | macos); [ "$out" = "$want" ]; check $? "$2: run, on macOS $out ($((SECONDS - t)) s)"
  [ "$out" = "$want" ] || tail -5 "$dir/err"
  out=$(uvm run --rm "$image" -- hello.sh 7 2> /dev/null); code=$?; [ $code = 7 ] && [ "$out" = "hello from the layer" ]; check $? "$2: the layer's bin folder is on PATH, exit code 7 comes back"
  uvm run --rm "$image" -- cat /Volumes/uvmdata/data.bin > "$dir/data" 2> /dev/null; out=$(uvm run --rm "$image" -- cat /Volumes/uvmdata/data.sha256 2> /dev/null)
  [ "$(shasum -a 256 < "$dir/data" | cut -d' ' -f1)" = "$out" ]; check $? "$2: 8 MB of the layer come out whole"
  uvm run -d --name $name "$image" > /dev/null 2> "$dir/err"; check $? "$2: run -d"
  uvm cp "$dir/data" $name:/Volumes/uvmwork/in && uvm cp $name:/Volumes/uvmwork/in "$dir/back" && cmp -s "$dir/data" "$dir/back"; check $? "$2: cp in and out"
  out=$(printf 'one\ntwo\n' | uvm exec -i $name -- /bin/bash -c 'wc -l; echo err >&2; exit 3' 2> "$dir/err2" | tr -d ' '); code=$?; [ $code = 3 ] && [ "$out" = 2 ] && grep -q err "$dir/err2"; check $? "$2: exec with stdin, stdout, stderr and its exit code"
  t=$SECONDS; uvm stop $name > /dev/null 2>&1; check $? "$2: stop ($((SECONDS - t)) s)"
  uvm start $name > /dev/null 2>&1 && uvm exec $name -- true; check $? "$2: start again"
  uvm rm -f $name > /dev/null 2>&1
}

if [ "$1" = first ]; then
  for v in 13.0/22A380 10.13.6/17G65 26.7.5/25G450; do
    build=${v#*/} v=${v%/*} src=$dir/src; rm -rf "$src"; mkdir -p "$src"
    printf '#!/bin/sh\necho hello from the layer\nexit ${1:-0}\n' > "$src/hello.sh"
    head -c 8000000 /dev/urandom > "$src/data.bin"; shasum -a 256 < "$src/data.bin" | cut -d' ' -f1 > "$src/data.sha256"
    cat > "$src/uvm.yaml" <<Y
from: recovery:$v
cpus: 4
memory: 4GiB
disk: 256MiB
layer:
  path: [bin]
provision:
  - copy: { src: ./hello.sh, dst: bin/hello.sh }
  - copy: { src: ./data.bin, dst: data.bin }
  - copy: { src: ./data.sha256, dst: data.sha256 }
  - run: chmod 755 bin/hello.sh && bin/hello.sh > built.txt
Y
    t=$SECONDS; uvm build -t "local/v$v" "$src" > "$dir/log" 2>&1; code=$?; [ $code = 0 ] || tail -8 "$dir/log"; check $code "$v: build ($((SECONDS - t)) s)"
    [ $code = 0 ] || continue
    try "local/v$v" "$v" "$build"
    [ "$v" = 26.7.5 ] && continue
    uvm push "local/v$v" "$ref-$v" > "$dir/log" 2>&1; code=$?; sed -n 's/^  \(\/[^ ]*\) (.*/\1/p' "$dir/log" | sort | tr '\n' ' '; echo; [ $code = 0 ] || tail -5 "$dir/log"; check $code "$v: push"
    uvm rmi "local/v$v"
  done
else
  [ ! -d "$HOME/Library/Application Support/macos-uvm/cache/bases" ]; check $? "this Mac has no base yet"
  for v in 13.0/22A380 10.13.6/17G65; do
    build=${v#*/} v=${v%/*}
    t=$SECONDS; uvm pull "$ref-$v" > "$dir/log" 2>&1; code=$?; grep "fetching\|making" "$dir/log"; [ $code = 0 ] || tail -8 "$dir/log"; check $code "$v: pull, with the base made here from Apple's files ($((SECONDS - t)) s)"
    [ $code = 0 ] && try "$ref-$v" "$v" "$build"
  done
fi
exit $bad
