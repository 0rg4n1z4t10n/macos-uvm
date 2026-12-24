# Direct boot with Apple's kernel: process 1's load to the first web answer, disk as an SSD against a turning one. Makes the images that the next scripts use.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j4 > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
hv=$GITHUB_WORKSPACE/vmm/ci/../hv/build; rm -rf "$OUT/turning"; cp -R vmm/hv "$OUT/turning"; rm -rf "$OUT/turning/build"; sed -i '' 's/buf\[217\] = 1;/buf[217] = 0;/' "$OUT/turning/src/lib/pci_ahci.c"
make -C "$OUT/turning" -j4 > "$OUT/make2.log" 2>&1; cp "$OUT/turning/build/uvm-vmm-core" "$hv/uvm-vmm-core-turning"; md5 -q "$hv"/uvm-vmm-core*
make -C vmm/guest 2>&1 | grep -E "error:|warning:"; cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1; : > empty.txt
image base WARM=$OUT/empty.txt BOOT_ARGS=serial=0
web base ssd-1; uc exec -- /usr/local/uvm/resident -l $FILES > warm-ssd.txt; awk 'NF == 2 {n += $2} END {print n / 1024 " MB to read ahead"}' warm-ssd.txt; cp warm-ssd.txt log/
VMM_CORE=$hv/uvm-vmm-core-turning web base turning-1; uc exec -- /usr/local/uvm/resident $FILES | head -2
web base ssd-2; VMM_CORE=$hv/uvm-vmm-core-turning web base turning-2
