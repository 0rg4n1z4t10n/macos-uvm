# Why doesn't AppleEFIRuntime publish efi-runtime (AppleEFINVRAM's match)? Disassemble its start.
cd "$OUT"
lldb -b -o "target create vm/boot.kc" -o "disassemble -n 'AppleEFIRuntime::start(IOService*)'" -o "disassemble -n 'AppleEFINVRAM::start(IOService*)' -c 120" 2>&1 | grep -v "^warning\|command script\|settings set\|^$" | head -260
