#!/bin/bash
# vzcatch.sh OUTFILE: if this Mac lets us debug VZ's VM process (SIP off),
# wait for it, stop where VZ's instruction emulator formats its "FIXME"
# message, and print that message (it names the opcode, prefix, REX, ModRM
# and instruction bytes VZ can't decode). Runs in the background.
out=$1
if ! csrutil status 2>/dev/null | grep -qi disabled; then
  echo "SIP is on ($(csrutil status 2>/dev/null)); can't attach to VZ's VM process" > "$out"; exit 0
fi
cat > /tmp/vzcatch.lldb <<'L'
process attach --name com.apple.Virtualization.VirtualMachine --waitfor
breakpoint set --shlib com.apple.Virtualization.VirtualMachine --address 0x2359da
breakpoint command add 1
register read rdi rsi rdx rcx r8 r9
memory read -f s -c 1 $rdi
memory read -f s -c 1 $rsi
memory read -f s -c 1 $rdx
memory read -f s -c 1 $rcx
memory read -f s -c 1 $r8
bt 12
DONE
continue
L
sudo -n perl -e 'alarm 170; exec @ARGV' lldb --batch -s /tmp/vzcatch.lldb > "$out" 2>&1 || true
