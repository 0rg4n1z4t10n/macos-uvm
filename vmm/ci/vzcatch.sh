#!/bin/bash
# vzcatch.sh OUTFILE: if this Mac lets us debug VZ's VM process (SIP off),
# wait for it, stop where VZ's instruction emulator formats its "FIXME"
# message, and print that message (it names the opcode, prefix, REX, ModRM
# and instruction bytes VZ can't decode). Runs in the background.
out=$1
if ! csrutil status 2>/dev/null | grep -qi disabled; then
  echo "SIP is on ($(csrutil status 2>/dev/null)); can't attach to VZ's VM process" > "$out"; exit 0
fi
# At VZ's ud2 (after it os_log()s the FIXME text, which the unified log
# redacts), the message is still in callee-saved registers: print every
# register of the top frames as a string.
cat > /tmp/vzcatch.lldb <<'L'
process handle SIGSTOP -s false -n false
continue
L
cat > /tmp/vzcrash.lldb <<'L'
bt 10
frame select 0
register read
memory read -f s -c 1 $rbx
memory read -f s -c 1 $r12
memory read -f s -c 1 $r13
memory read -f s -c 1 $r14
memory read -f s -c 1 $r15
memory read -f s -c 1 $rdi
memory read -f s -c 1 $rsi
frame select 1
memory read -f s -c 1 $rbx
memory read -f s -c 1 $r12
memory read -f s -c 1 $r13
memory read -f s -c 1 $r14
memory read -f s -c 1 $r15
frame select 2
register read rbx r12 r13 r14 r15
memory read -f s -c 1 $rbx
memory read -f s -c 1 $r12
memory read -f s -c 1 $r13
memory read -f s -c 1 $r14
memory read -f s -c 1 $r15
memory read -f x -s 1 -c 32 $r14
memory read -f x -s 1 -c 32 $r15
frame select 4
register read rbx r12 r13 r14 r15
memory read -f x -s 1 -c 32 $rbx
memory read -f x -s 1 -c 32 $r14
L
# lldb's --waitfor matches the 16-character process name, so find the pid.
pid=""
for _ in $(seq 300); do
  pid=$(pgrep -f "com.apple.Virtualization.VirtualMachine.xpc" | head -1); [ -n "$pid" ] && break; sleep 0.1
done
[ -n "$pid" ] || { echo "VZ VM process never appeared" > "$out"; exit 0; }
echo "attaching to pid $pid ($(csrutil status 2>/dev/null))" > "$out.head"
sudo -n perl -e 'alarm 170; exec @ARGV' lldb --batch -p "$pid" -s /tmp/vzcatch.lldb -K /tmp/vzcrash.lldb > "$out" 2>&1 || true
