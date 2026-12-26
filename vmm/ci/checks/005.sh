# uvm's Swift programs that Linux built for release 0.0.9, started on a Mac without a VM: packaging/linux/mac-trial.sh's first part, line by line in this log.
run=${RUN:-51881436648} p=$PWD/from-linux; mkdir -p "$p"
GH_TOKEN=${GH_TOKEN:-$GITHUB_TOKEN} gh run download "$run" -R "$GITHUB_REPOSITORY" -n swift-from-linux -D "$p" || exit 1
chmod +x "$p"/bin/* "$p"/checks/*.sh; sw_vers; file "$p"/bin/*
crash() { timeout_ 90 xcrun lldb --batch -o run -k "bt 30" -k "register read" -k "disassemble --pc" -k quit -- "$@" 2>&1 | tail -60; }
timeout_() { perl -e 'alarm shift; exec @ARGV' "$@"; }
said() { local name=$1; shift; if timeout_ 120 "$@" > said.txt 2>&1 < /dev/null; then echo "PASS: $name"; else echo "FAIL: $name ($?): $(head -c 600 said.txt)"; return 1; fi; }
steps=$p/bin/swift-steps crashes=0
"$steps" > steps.txt 2>&1 || { echo "FAIL: swift-steps doesn't start"; crash "$steps"; }
while read -r n name; do
  said "step $n $name" "$steps" "$n" || { [ $((crashes += 1)) -gt 2 ] || crash "$steps" "$n"; }
done < steps.txt
said "uvm --version" "$p/bin/uvm" --version || crash "$p/bin/uvm" --version
said "uvm --help" "$p/bin/uvm" --help; said "uvm ls" "$p/bin/uvm" ls
swiftc -swift-version 5 "$p/checks/main.swift" -o real && "$p/checks/run.sh" "$PWD/real" > answers.txt
said "answers like Apple's Foundation" "$p/checks/run.sh" "$p/bin/swift-check" "$PWD/answers.txt" || cat said.txt | head -60
