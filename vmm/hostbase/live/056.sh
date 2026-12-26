# Does a Mac last if one VM's four processors are kept and used again (vmm/tools/hvkeep.c, docs/silent-macs.md)? 200 rounds in steps, on one Mac, once.
if [ "${GITHUB_RUN_ATTEMPT:-1}" != 1 ]; then echo "lost before, not tried again"; exit 0; fi
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; beacon; sw_vers | tail -2 | tr '\n' ' '; sysctl -n machdep.cpu.brand_string hw.ncpu | tr '\n' ' '; echo
cd "$W/vmm/tools" && clang -O2 -o "$OUT/hvkeep" hvkeep.c -framework Hypervisor && codesign -f -s - --entitlements hv.entitlements "$OUT/hvkeep" || exit 1; cd "$OUT" || exit
{ ./hvkeep one:10 four:20 guest:20 four:50 guest:100; echo "$(date -u +%T) hvkeep has ended with $?"; } 2>&1 | while IFS= read -r l; do echo "$l"; echo "$l" >> beacon.txt; done
for i in 1 2 3 4 5 6; do sleep 10; echo "$(date -u +%T) still here after $((i * 10)) s"; done
