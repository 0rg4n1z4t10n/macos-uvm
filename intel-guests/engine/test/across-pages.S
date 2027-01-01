/* A kernel of its own for the tests: from multiboot's 32 bits to 64, with the first gigabyte mapped by 4 KB pages, then main(). across-pages.sh builds it. */
	.section .text.start, "ax"
	.code32
	.globl start
header:	.long 0x1badb002, 0x10000, -(0x1badb002 + 0x10000), header, header, 0, 0, start
start:	cli
	movl $stack_top, %esp
	movl $level4, %edi
	xorl %eax, %eax
	movl $((516 * 4096) / 4), %ecx
	cld
	rep stosl
	movl $(level3 + 3), level4
	movl $(level2 + 3), level3
	movl $(level1 + 3), %eax
	movl $level2, %edi
1:	movl %eax, (%edi)
	addl $4096, %eax
	addl $8, %edi
	cmpl $(level2 + 4096), %edi
	jne 1b
	movl $3, %eax
	movl $level1, %edi
	movl $(512 * 512), %ecx
2:	movl %eax, (%edi)
	addl $4096, %eax
	addl $8, %edi
	loop 2b
	movl %cr4, %eax
	orl $0x6a0, %eax
	movl %eax, %cr4
	movl $level4, %eax
	movl %eax, %cr3
	movl $0xc0000080, %ecx
	rdmsr
	orl $0x900, %eax
	wrmsr
	movl %cr0, %eax
	orl $0x80010003, %eax
	andl $~4, %eax
	movl %eax, %cr0
	lgdt gdtr
	ljmp $8, $long
	.code64
long:	movl $16, %eax
	movl %eax, %ds
	movl %eax, %es
	movl %eax, %ss
	xorl %ebp, %ebp
	call main
3:	cli
	hlt
	jmp 3b
	.align 8
gdt:	.quad 0, 0x00af9b000000ffff, 0x00cf93000000ffff
gdtr:	.word . - gdt - 1
	.long gdt
	.bss
	.align 4096
	.globl level4, level2
level4:	.skip 4096
level3:	.skip 4096
level2:	.skip 4096
	.skip 4096
level1:	.skip 512 * 4096
	.skip 16384
stack_top:
