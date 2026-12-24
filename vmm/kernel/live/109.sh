# Which bundle of recovery's collection starts tmpfs, and what the smaller sets lack.
cd "$OUT"; K="$GITHUB_WORKSPACE/vmm/kernel"
for k in apple loaded minimal; do echo "== $k.kc"; python3 "$K/kcplist.py" kc/$k.kc tmpfs BSDKextStarter 2>&1 | cut -c1-1800; done
