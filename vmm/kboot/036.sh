# Disassemble AppleEFIRuntime::start and AppleEFINVRAM::start (lldb can't read the collection).
cd "$OUT"
python3 -m pip install -q --user capstone 2>&1 | tail -1
python3 "$GITHUB_WORKSPACE/vmm/tools/kcdis.py" vm/boot.kc __ZN15AppleEFIRuntime5startEP9IOService __ZN13AppleEFINVRAM5startEP9IOService | head -400
