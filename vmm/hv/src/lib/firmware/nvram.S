# The code in nvram.h: clang -target x86_64-linux -c nvram.S && llvm-objcopy -O binary -j .text nvram.o
.intel_syntax noprefix
.text
# table: size of the name, size of the value, GUID, name, value
.globl get
get:
 push rsi
 push rdi
 lea rsi, [rip + table + 24]
 mov rdi, rcx
 mov ecx, [rip + table]
 cld
 repe cmpsb
 jne none
 lea rsi, [rip + table + 8]
 mov rdi, rdx
 mov ecx, 16
 repe cmpsb
 jne none
 mov eax, [rip + table + 4]
 mov rcx, rax
 xchg rax, [r9]
 cmp rax, rcx
 jb small
 test r8, r8
 je 1f
 mov dword ptr [r8], 7
1: mov rdi, [rsp + 0x38]
 lea rsi, [rip + table + 24]
 mov eax, [rip + table]
 add rsi, rax
 rep movsb
done:
 xor eax, eax
 pop rdi
 pop rsi
 ret
none:
 mov al, 14
 jmp error
small:
 mov al, 5
error:
 movzx eax, al
 bts rax, 63
 pop rdi
 pop rsi
 ret
.balign 16
.globl next
next:
 push rsi
 push rdi
 cmp word ptr [rdx], 0
 jne none
 mov eax, [rip + table]
 mov r10, rax
 xchg rax, [rcx]
 cmp rax, r10
 jb small
 mov rcx, r10
 lea rsi, [rip + table + 24]
 mov rdi, rdx
 cld
 rep movsb
 lea rsi, [rip + table + 8]
 mov rdi, r8
 movsq
 movsq
 jmp done
.org 0xc0
table:
