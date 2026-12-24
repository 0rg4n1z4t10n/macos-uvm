# Which bundle of recovery's collection starts tmpfs, and what the smaller sets lack.
cd "$GITHUB_WORKSPACE"; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || grep -A3 error "$OUT/make.log" | head -20; ls -la vmm/hv/build/uvm-vmm-core
cd "$OUT"; K="$GITHUB_WORKSPACE/vmm/kernel"
for k in apple loaded minimal; do echo "== $k.kc"; python3 "$K/kcplist.py" kc/$k.kc tmpfs BSDKextStarter 2>&1 | cut -c1-1800; done
