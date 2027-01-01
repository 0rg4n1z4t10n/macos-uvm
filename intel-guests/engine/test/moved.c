/* The same code at many addresses, as macOS gives them to a program that starts again and again: process 1 copies some functions to new memory, at an address drawn
 * anew each time, and compares what they say with the first. They use what depends on the address: constants, calls, jumps by a table, a number for the x87. One
 * constant lies across a page's end, and its second half differs from copy to copy. One copy lies in the first 64 KB, with nothing of a program below it. */
#include "xnu.h"

enum { COPIES = 60, CHILDREN = 4, SIZE = 0x4000, PROT_RWX = 7, MAP_PRIVATE_FIXED_ANON = 0x1012 };

__asm__ (
    ".p2align 14\n_moving:\n"
    "\tpushq %rbx\n\tpushq %r12\n\tmovl %edi, %ebx\n\txorl %r12d, %r12d\n"
    "1:\tmovl %ebx, %eax\n\tandl $7, %eax\n\tleaq _targets(%rip), %rcx\n\tmovslq (%rcx,%rax,4), %rax\n\taddq %rcx, %rax\n\tcallq *%rax\n\taddl %eax, %r12d\n"
    "\tleaq 2f(%rip), %rax\n\tsubq _moving(%rip), %rax\n\taddq _moving(%rip), %rax\n\tjmpq *%rax\n\tud2\n"
    "2:\tcallq _far\n\txorl %eax, %r12d\n\troll $3, %r12d\n\tdecl %ebx\n\tjns 1b\n\tmovl %r12d, %eax\n\tpopq %r12\n\tpopq %rbx\n\tretq\n"
    "\t.p2align 2\n_targets:\n\t.long 3f-_targets, 4f-_targets, 5f-_targets, 6f-_targets, 7f-_targets, 8f-_targets, 9f-_targets, 3f-_targets\n"
    "3:\tmovl _numbers(%rip), %eax\n\timull %ebx, %eax\n\tretq\n"
    "4:\tmovdqu _numbers(%rip), %xmm0\n\tpaddd _numbers+16(%rip), %xmm0\n\tmovd %xmm0, %eax\n\tretq\n"
    "5:\tflds _numbers+4(%rip)\n\tfadds _numbers+8(%rip)\n\tfistpl -8(%rsp)\n\tmovl -8(%rsp), %eax\n\tretq\n"
    "6:\tleal _numbers(%rip), %eax\n\tleal _targets(%rip), %ecx\n\tsubl %ecx, %eax\n\tretq\n"
    "7:\tcvtsi2sd %ebx, %xmm1\n\tmulsd _numbers+32(%rip), %xmm1\n\tcvttsd2si %xmm1, %eax\n\tretq\n"
    "8:\tpushq $17\n\tpopq %rax\n\tcmpl $5, %ebx\n\tjne 3b\n\tretq\n"
    "9:\tcallq 10f\n10:\tpopq %rax\n\tleaq 10b(%rip), %rcx\n\tsubq %rcx, %rax\n\taddl $9, %eax\n\tretq\n"
    "\t.p2align 12\n\t.space 4093\n_across:\tmovl $0x11223344, %eax\n\tretq\n"
    "\t.p2align 4\n_far:\n\tleaq _numbers(%rip), %rdx\n\tmovl 12(%rdx), %eax\n\taddl %ebx, %eax\n\tjmp 11f\n\t.p2align 12\n11:\taddl $77, %eax\n\tretq\n"
    "\t.p2align 4\n_numbers:\n\t.long 12345, 0x40490fdb, 0x42c80000, 99\n\t.long 5, 6, 7, 8\n\t.quad 0x3ff8000000000000\n\t.p2align 14\n");
extern const char moving[], across[];

static long
rounds(uint64_t seed)
{
	const int expected = ((int (*)(int))moving)(40);
	long wrong = 0;

	for (int i = 0; i < COPIES; i++) {
		seed = (seed ^ seed >> 30) * 0xbf58476d1ce4e5b9ull + 0x9e3779b97f4a7c15ull;
		uint64_t to = i == COPIES / 2 ? 0xc000 : 0x200000000ull + (seed >> 32 & 0xfffffff) * 0x4000;
		if (call(SYS_mmap, (long)to, SIZE, PROT_RWX, MAP_PRIVATE_FIXED_ANON, -1, 0) != (long)to) {
			return 1000;
		}
		for (int j = 0; j < SIZE / 8; j++) {
			((volatile uint64_t *)to)[j] = ((const uint64_t *)moving)[j];
		}
		((volatile uint8_t *)to)[across - moving + 4] = (uint8_t)i; /* the last byte of a constant, on the next page */
		for (int j = 0; j < 3; j++) {
			wrong += ((int (*)(int))to)(40) != expected;
			wrong += ((int (*)(void))(to + (uint64_t)(across - moving)))() != (i << 24 | 0x223344);
		}
	}
	return wrong;
}

__attribute__((noreturn, used)) static void
run(void)
{
	long bad, status = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	bad = rounds(1);
	report("UVM-INIT wrong in the first process: ", bad);
	for (int i = 0; i < CHILDREN; i++) {
		int is_child = 0;
		if (fork_self(&is_child) < 0) {
			bad += 1000000;
		}
		if (is_child) {
			long wrong = rounds((uint64_t)i + 2);
			call(SYS_exit, wrong > 99 ? 99 : wrong, 0, 0, 0, 0, 0);
		}
	}
	for (int i = 0; i < CHILDREN; i++) {
		call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
		bad += (status >> 8 & 255) + (status & 127) * 1000;
	}
	report("UVM-INIT wrong in all: ", bad);
	end();
}
