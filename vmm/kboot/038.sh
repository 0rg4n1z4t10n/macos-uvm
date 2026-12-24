# AppleEFIRuntime::start needs a root device tree property that is OSData and doesn't start with "TIANO",
# and two globals set: name the pointer slots it loads.
cd "$OUT"
/tmp/cs/bin/python "$GITHUB_WORKSPACE/vmm/tools/kcdis.py" vm/boot.kc __ZN15AppleEFIRuntime5startEP9IOService | grep -- "->" 
