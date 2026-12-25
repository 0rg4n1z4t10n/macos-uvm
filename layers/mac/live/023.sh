# The Node recipe with the published tool, and last what a program in the VM can do with the vmcall instruction, as it may end the VM.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
curl -fsSL -o uvm.pkg "https://github.com/$GITHUB_REPOSITORY/releases/download/v0.0.5/macos-uvm-0.0.5.pkg" && sudo installer -pkg uvm.pkg -target / > /dev/null
uvm=$(command -v uvm || echo /usr/local/bin/uvm)
"$L/tools/fetch.sh" node x86_64
limit 900 "$uvm" build -t layer-node:test "$L/node" > log/uvm-build.log 2>&1; echo "uvm build: status $?"; tail -15 log/uvm-build.log
limit 200 "$uvm" run --rm layer-node:test -- /bin/bash -c 'node --version && npm --version' > log/uvm-run.log 2>&1; echo "uvm run: status $?"; tail -5 log/uvm-run.log
printf '#include <stdio.h>\nint main(void) { puts("before"); fflush(stdout); __asm__ volatile("vmcall" : : "a"(0)); puts("after"); return 0; }\n' > vmcall.c && cc -o vmcall vmcall.c
start call || exit 1
uc put -m 755 vmcall /Volumes/uvmwork/vmcall
uc exec --timeout 20 -- /Volumes/uvmwork/vmcall; echo "vmcall: status $?"
uc exec --timeout 20 -- /bin/echo "the VM is still there"; echo "status $?"; tail -3 vm-call/vmm.err
stop
