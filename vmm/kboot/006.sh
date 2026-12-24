# kcload.py: what the differing words are.
cd "$OUT"
time python3 "$GITHUB_WORKSPACE/vmm/tools/kcload.py" kc/boot.kc kdump 2>&1 | grep -v __REGION
