# What do AppleEFIRuntime and AppleEFINVRAM match on (from the collection's prelink info)?
cd "$OUT"
python3 "$GITHUB_WORKSPACE/vmm/tools/kcplist.py" vm/boot.kc AppleEFIRuntime AppleEFINVRAM | grep -vE "<key>(CFBundleSignature|DTXcode|DTSDK|DTPlatform|BuildMachine|DTCompiler)" | head -150
