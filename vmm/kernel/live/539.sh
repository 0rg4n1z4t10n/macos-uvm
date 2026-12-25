# 539 lost its Mac when a block was mapped with no permission at all, to be split before use (539-lost3.log). One way at a time now, with the log saved between:
# through a second mapping, which doesn't say that it is a large page, and mapped with fewer permissions first (1 read, 2 write, 4 execute).
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvmap "$T/hvmap.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvmap || exit 1
for way in alias refused 4 1; do echo "== $(date -u +%T) hvmap $way"; sleep 9; ./hvmap $way; echo "exit $?"; done
