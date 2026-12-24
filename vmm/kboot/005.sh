# kcload.py again (fixup stride for pointer format 11, kernel sections).
cd "$OUT"
time python3 "$GITHUB_WORKSPACE/vmm/tools/kcload.py" kc/boot.kc kdump 2>&1 | grep -v __REGION
