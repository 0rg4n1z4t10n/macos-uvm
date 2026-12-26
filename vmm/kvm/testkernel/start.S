#define MB_MAGIC 0x1BADB002
#define MB_FLAGS 0x3
#define TRAMPOLINE 0x8000
#define TR(sym) (sym - trampoline + TRAMPOLINE)

#define CODE64 0x08
#define DATA 0x10
#define CODE32 0x18

	.section .multiboot, "a"
	.align 4
	.long MB_MAGIC, MB_FLAGS, -(MB_MAGIC + MB_FLAGS)

	.section .text
	.code32
	.global _start
_start:
	cli
	cld
	mov %eax, boot_magic
	mov %ebx, boot_info
	mov %esi, first_regs
	mov %edi, first_regs + 4
	mov %ebp, first_regs + 8
	mov %esp, first_regs + 12
	mov %ecx, first_regs + 16
	mov %edx, first_regs + 20
	mov %cr0, %eax
	mov %eax, boot_cr0
	mov $boot_stack_top, %esp
	pushfl
	popl boot_eflags

	/* 4 GB identity map in 2 MB pages; uncached from 3 GB up. */
	mov $pml4, %edi
	movl $pdpt + 3, (%edi)
	mov $pdpt, %edi
	mov $page_dirs + 3, %eax
	mov $4, %ecx
1:	mov %eax, (%edi)
	add $8, %edi
	add $4096, %eax
	loop 1b
	mov $page_dirs, %edi
	mov $0x83, %eax
	mov $2048, %ecx
2:	cmp $0xc0000000, %eax
	jb 3f
	or $0x18, %eax
3:	mov %eax, (%edi)
	add $8, %edi
	add $0x200000, %eax
	loop 2b

	lgdt gdt_pointer
	call enable_long_mode
	ljmp $CODE64, $start64

enable_long_mode:
	mov %cr4, %eax
	or $0x620, %eax			/* PAE, OSFXSR, OSXMMEXCPT */
	mov %eax, %cr4
	mov $pml4, %eax
	mov %eax, %cr3
	mov $0xc0000080, %ecx
	rdmsr
	or $0x900, %eax			/* LME, NXE */
	wrmsr
	mov %cr0, %eax
	and $0x9fffffff, %eax		/* CD, NW off */
	or $0x80010023, %eax		/* PG, WP, NE, MP, PE */
	mov %eax, %cr0
	ret

	.code64
start64:
	mov %r8, first_high_regs + 0
	mov %r9, first_high_regs + 8
	mov %r10, first_high_regs + 16
	mov %r11, first_high_regs + 24
	mov %r12, first_high_regs + 32
	mov %r13, first_high_regs + 40
	mov %r14, first_high_regs + 48
	mov %r15, first_high_regs + 56
	fxsave first_fx + 0
	call load_data_segments
	mov $boot_stack_top, %rsp
	xor %ebp, %ebp
	call kernel_main
1:	hlt
	jmp 1b

load_data_segments:
	mov $DATA, %eax
	mov %eax, %ds
	mov %eax, %es
	mov %eax, %ss
	xor %eax, %eax
	mov %eax, %fs
	mov %eax, %gs
	ret

	/* Copied to TRAMPOLINE; a started CPU enters here in real mode. */
	.global trampoline, trampoline_end
	.code16
trampoline:
	cli
	xor %ax, %ax
	mov %ax, %ds
	lgdtl TR(trampoline_gdt_pointer)
	mov %cr0, %eax
	or $1, %al
	mov %eax, %cr0
	ljmpl $CODE32, $TR(trampoline32)
	.code32
trampoline32:
	mov $DATA, %eax
	mov %eax, %ds
	mov %eax, %es
	mov %eax, %ss
	mov $TRAMPOLINE + 0x1000, %esp
	call *TR(trampoline_enable)
	lgdt gdt_pointer
	ljmp $CODE64, $ap_start64
	.align 4
trampoline_enable:
	.long enable_long_mode
trampoline_gdt_pointer:
	.word gdt_end - gdt - 1
	.long gdt
trampoline_end:

	.code64
ap_start64:
	mov %r8, first_high_regs + 64
	mov %r9, first_high_regs + 72
	mov %r10, first_high_regs + 80
	mov %r11, first_high_regs + 88
	mov %r12, first_high_regs + 96
	mov %r13, first_high_regs + 104
	mov %r14, first_high_regs + 112
	mov %r15, first_high_regs + 120
	fxsave first_fx + 512
	call load_data_segments
	mov ap_stack, %rsp
	xor %ebp, %ebp
	call ap_main
1:	hlt
	jmp 1b

	.align 16
	.global stubs
stubs:
	.set vector, 0
	.rept 256
	.align 16
	.if vector != 8 && (vector < 10 || vector > 14) && vector != 17 && vector != 21 && vector != 29 && vector != 30
	push $0
	.endif
	push $vector
	jmp common
	.set vector, vector + 1
	.endr

common:
	push %rax
	push %rbx
	push %rcx
	push %rdx
	push %rsi
	push %rdi
	push %rbp
	push %r8
	push %r9
	push %r10
	push %r11
	push %r12
	push %r13
	push %r14
	push %r15
	cld
	cmpq $7, 120(%rsp)		/* fxsave faults while CR0.TS is set */
	jne 1f
	clts
1:	mov %rsp, %rdi
	mov %rsp, %rbx
	and $-16, %rsp
	sub $512, %rsp
	fxsave (%rsp)
	call interrupt
	fxrstor (%rsp)
	mov %rbx, %rsp
	pop %r15
	pop %r14
	pop %r13
	pop %r12
	pop %r11
	pop %r10
	pop %r9
	pop %r8
	pop %rbp
	pop %rdi
	pop %rsi
	pop %rdx
	pop %rcx
	pop %rbx
	pop %rax
	add $16, %rsp
	iretq

	.global checkpoint, rewind
checkpoint:
	mov %rbx, (%rdi)
	mov %rbp, 8(%rdi)
	mov %r12, 16(%rdi)
	mov %r13, 24(%rdi)
	mov %r14, 32(%rdi)
	mov %r15, 40(%rdi)
	mov %rsp, 48(%rdi)
	mov (%rsp), %rax
	mov %rax, 56(%rdi)
	xor %eax, %eax
	ret
rewind:
	mov (%rdi), %rbx
	mov 8(%rdi), %rbp
	mov 16(%rdi), %r12
	mov 24(%rdi), %r13
	mov 32(%rdi), %r14
	mov 40(%rdi), %r15
	mov 48(%rdi), %rsp
	mov 56(%rdi), %rax
	mov %rax, (%rsp)
	mov $1, %eax
	ret

	.section .rodata
	.align 8
	.global gdt
gdt:
	.quad 0
	.quad 0x00af9b000000ffff
	.quad 0x00cf93000000ffff
	.quad 0x00cf9b000000ffff
gdt_end:
gdt_pointer:
	.word gdt_end - gdt - 1
	.quad gdt

	.section .data
	.align 8
	.global boot_magic, boot_info, boot_cr0, boot_eflags, ap_stack
boot_magic:	.long 0
boot_info:	.long 0
boot_cr0:	.long 0
boot_eflags:	.long 0
ap_stack:	.quad 0

	.section .bss
	.align 4096
	.global pml4, pdpt
pml4:		.skip 4096
pdpt:		.skip 4096
page_dirs:	.skip 4 * 4096
	.skip 65536
boot_stack_top:

	.section .note.GNU-stack, "", @progbits

	.section .text
	.code64
	.global user_mode_run, syscall_entry
	/* Enters ring 3 with sysretq; the user code comes back 101 times. */
user_mode_run:
	push %rbx
	push %rbp
	push %r12
	push %r13
	push %r14
	push %r15
	mov %rsp, kernel_rsp
	mov %rdi, %rsp
	lea user_code, %rcx
	mov $0x2, %r11
	mov $0x1234, %edi
	xor %ebx, %ebx
	sysretq
user_code:
	mov %cs, %esi
	syscall
	inc %edi
	inc %ebx
	jmp user_code
syscall_entry:
	cmp $100, %ebx
	je 1f
	sysretq
1:	mov kernel_rsp, %rsp
	sti
	mov %rsi, %rax
	shl $32, %rax
	mov %edi, %edi
	or %rdi, %rax
	pop %r15
	pop %r14
	pop %r13
	pop %r12
	pop %rbp
	pop %rbx
	ret
	.section .bss
kernel_rsp: .skip 8
