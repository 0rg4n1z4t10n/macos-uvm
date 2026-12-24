# Direct kernel boot with and without extra vCPUs that map the guest's memory (UVM_VMM_MEM=warm), taking turns. One small VM stays open all the time (hvstress -H): does the Mac last longer?
sudo mdutil -a -i off > /dev/null 2>&1
nohup "$GITHUB_WORKSPACE/vmm/ci/memlog.sh" "$PWD/log/mem.txt" > /dev/null 2>&1 &
t=$GITHUB_WORKSPACE/vmm/tools
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
for x in hvstress hvbench; do clang -O2 -o $x "$t/$x.c" -framework Hypervisor && codesign -f -s - --entitlements "$t/hv.entitlements" $x || exit 1; done
nohup ./hvstress -H -w 100000 1 vm > log/hold.txt 2>&1 &
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45)
for v in a b c d; do
  "$T" kc-plain-$v "${base[@]}"
  "$T" kc-warm-$v "${base[@]}" UVM_VMM_MEM=warm
  grep -h "warm-up" log/vmm-kc-warm-$v.err
done
