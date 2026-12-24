# 036 again with capstone in a venv.
cd "$OUT"
[ -x /tmp/cs/bin/python ] || { python3 -m venv /tmp/cs && /tmp/cs/bin/pip install -q capstone; }
/tmp/cs/bin/python "$GITHUB_WORKSPACE/vmm/tools/kcdis.py" vm/boot.kc __ZN15AppleEFIRuntime5startEP9IOService __ZN13AppleEFINVRAM5startEP9IOService | head -400
