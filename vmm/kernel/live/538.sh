#now
# 536: hv_vm_map takes a 2 MB block only whole and lined up, so the starts of 537 have plain memory: ended. Can a part of a mapped block be changed afterwards?
pkill -f cmd-537.sh; sleep 1; for p in $(pgrep -f uvm-vmm-core); do sudo kill -QUIT "$p"; done; for _ in $(seq 40); do pgrep -f uvm-vmm-core > /dev/null || break; sleep 0.5; done; pgrep -fl uvm-vmm-core
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvmap "$T/hvmap.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvmap && ./hvmap parts; echo "exit $?"
