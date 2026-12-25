# What a first use of memory costs on this Mac without a VM. The smallest guest (hvbench mem) lost the Mac with plain memory already
# (535-lost1.log), so it isn't run any more; the real guest follows.
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvbench "$T/hvbench.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvbench || exit 1
./hvbench -t 60 -m 1024 host; ./hvbench -t 60 -m 1024 host
