# uvm with from: host, all of it, after the fixes (vmm/hostbase/uvm/from-host.patch): build an image, push it to a registry on this Mac, forget it, pull it, run it. Four starts. First
# whether it also compiles for Apple silicon, where other files take part.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1
unset NET; onto=$(cat "$H/uvm/onto"); rm -rf uvm-src; git init -q uvm-src; cd uvm-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$onto" && git checkout -q FETCH_HEAD && git apply "$H/uvm/from-host.patch" || exit 1
( time swift build --product uvm ) 2>&1 | grep "error\|Compiling uvm\|Build\|real" | tail -20; uvm=$PWD/.build/debug/uvm; [ -x "$uvm" ] || exit 1
( time swift build --arch arm64 --scratch-path .build-arm64 --product uvm ) 2>&1 | grep "error\|Build\|real" | tail -20
cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"; cd ..
uvm() { "$uvm" "$@"; }
export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$PWD/uvm-home UVM_INSECURE_REGISTRIES=127.0.0.1:5055
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
for i in recovery:mine apple-copy:bad; do f=${i%:*}; cp -R uvm-src/examples/$f "image-${i#*:}" 2> /dev/null || cp -R uvm-src/scripts/test-images/$f "image-${i#*:}"; done
perl -pi -e 's/^from: recovery.*/from: host/' image-*/uvm.yaml; grep from: image-*/uvm.yaml
( time uvm build -t local/host-test image-mine ) 2>&1 | tail -30; check "build from the host's macOS" 'uvm images | grep -q host-test'; uvm images | grep -q host-test || exit 1
uvm inspect local/host-test | head -30
for i in 1 2 3; do uvm build -t local/host-bad image-bad 2>&1 | tail -2 | cut -c1-250; uvm images | grep -q host-bad && uvm rmi local/host-bad && echo "layer $i mounts"; done; uvm build -t local/host-bad image-bad > /dev/null 2>&1; uvm push --dry-run local/host-bad > bad.log 2>&1; check "push refuses a copy of the host's files" 'grep -q "apple-file\|Apple" bad.log'; tail -2 bad.log
python3 "$H/ci/registry.py" 5055 registry & reg=$!; sleep 1
( time uvm push local/host-test 127.0.0.1:5055/test/host:1 ) 2>&1 | tail -15; du -sk registry; du -ah registry | sort -h | tail -4
check "all that was pushed is smaller than 5 MB" '[ "$(du -sk registry | cut -f1)" -lt 5000 ]'
uvm rmi local/host-test local/host-bad; rm -rf "$UVM_HOME/cache"
( time uvm pull 127.0.0.1:5055/test/host:1 ) 2>&1 | tail -8
out=$(uvm run --rm --timing 127.0.0.1:5055/test/host:1 -- /bin/zsh -c '/Volumes/uvmdata/bin/hello.sh 7' 2>&1); st=$?; echo "$out" | tail -20
check "run: output and exit code 7 come back ($st)" '[ $st = 7 ] && grep -q "hello from macOS" <<< "$out"'
( time uvm run --rm 127.0.0.1:5055/test/host:1 -- /usr/bin/sw_vers ) 2>&1 | tail -8
kill $reg; rm -rf registry uvm-home
