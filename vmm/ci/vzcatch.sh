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
breakpoint set --shlib com.apple.Virtualization.VirtualMachine --address 0x23552e
breakpoint command add 1
register read rdi rsi rdx rcx r8 r9 rbx r12 r13 r14 r15
memory read -f s -c 1 $rdx
memory read -f x -s 1 -c 16 $rdx
x/8gx $rsp
DONE
breakpoint set --shlib com.apple.Virtualization.VirtualMachine --address 0x2359da
breakpoint command add 2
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
# lldb's --waitfor matches the 16-character process name, so find the pid.
pid=""
for _ in $(seq 300); do
  pid=$(pgrep -f "com.apple.Virtualization.VirtualMachine.xpc" | head -1); [ -n "$pid" ] && break; sleep 0.1
done
[ -n "$pid" ] || { echo "VZ VM process never appeared" > "$out"; exit 0; }
echo "attaching to pid $pid ($(csrutil status 2>/dev/null))" > "$out.head"
sudo -n perl -e 'alarm 170; exec @ARGV' lldb --batch -p "$pid" -s /tmp/vzcatch.lldb > "$out" 2>&1 || true
