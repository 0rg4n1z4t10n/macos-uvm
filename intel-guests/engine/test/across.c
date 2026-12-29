/* Process 1 and 12 children that run through 600 pages of code, from each into the next by a call or a jump, in two copies 64 MB apart, where the engine keeps one tag for
 * both. Each child changes pages of its own while it runs, and takes them away and puts them back. */
#include "xnu.h"

enum { PAGES = 600, CHILDREN = 12, AT_ONCE = 4 };
#define PAGE 4096L
#define FAR (64L << 20)
#define AT ((unsigned char *)0x210000000)

/* call, or the same call behind two jumps to the next page: what each page adds is a number at its byte 1 */
__asm__ (".text\n\t.p2align 12\n_calls:\n\tmovl $0, %ecx\n\tpushq %rcx\n0:\tcall _calls+4096\n\tpopq %rcx\n\taddl %ecx, %eax\n\tret\n"
    "\t.p2align 12\n_jumps:\n\tmovl $0, %ecx\n\taddl %ecx, %esi\n\ttestl %edi, %edi\n\tje _jumps+4096\n\tjmp _jumps+4096\n"
    "\t.p2align 12\n_ends:\n\tmovl $0, %ecx\n\tleal (%rcx,%rsi), %eax\n\tret\n\t.p2align 12\n\tnop\n");
extern const unsigned char calls[], jumps[], ends[];
typedef int (*Code)(int, int);

static void
lay(unsigned char *at, int i, unsigned number)
{
	const unsigned char *from = i == PAGES - 1 ? ends : i % 3 == 1 ? jumps : calls;

	for (int k = 0; k < 40; k++) {
		at[i * PAGE + k] = from[k];
	}
	*(unsigned *)(at + i * PAGE + 1) = number;
}

static unsigned
adds(int copy, int i)
{
	return (unsigned)(i * 7 + copy * 100003 + 1);
}

/* The pages in between add to esi, those that are called to eax: so the sum is right only if each page ran once, in its own copy. */
static long
work(int me, int rounds)
{
	unsigned sum[2] = {0, 0};
	long wrong = 0;

	for (int copy = 0; copy < 2; copy++) {
		for (int i = 0; i < PAGES; i++) {
			sum[copy] += adds(copy, i);
		}
	}
	for (int round = 0; round < rounds; round++) {
		for (int copy = 0; copy < 2; copy++) {
			unsigned char *at = AT + copy * FAR;
			int i = (me * 131 + round * 37 + copy) % PAGES;
			unsigned char *page = at + i * PAGE, *next = at + (i + 1) % PAGES * PAGE;
			wrong += (unsigned)((Code)at)(round & 1, 5) != sum[copy] + 5;
			if (me) {
				*(unsigned *)(page + 1) += (unsigned)me;
				sum[copy] += (unsigned)me;
				wrong += (unsigned)((Code)at)(round & 1, 0) != sum[copy];
				if (round % 4 == 3) {
					unsigned was = *(unsigned *)(next + 1);
					call(SYS_mmap, (long)next, PAGE, 7, 0x1012, -1, 0);
					lay(at, (i + 1) % PAGES, was + 3);
					sum[copy] += 3;
					wrong += (unsigned)((Code)at)(round & 1, 0) != sum[copy];
				}
			}
		}
	}
	return wrong;
}

__attribute__((noreturn, used)) static void
run(void)
{
	long bad, status = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	for (int copy = 0; copy < 2; copy++) {
		call(SYS_mmap, (long)(AT + copy * FAR), PAGES * PAGE, 7, 0x1012, -1, 0);
		for (int i = 0; i < PAGES; i++) {
			lay(AT + copy * FAR, i, adds(copy, i));
		}
	}
	bad = work(0, 6);
	report("UVM-INIT wrong in the first process: ", bad);
	for (int i = 0; i < CHILDREN + AT_ONCE - 1; i++) {
		int is_child = 0;
		if (i < CHILDREN && fork_self(&is_child) < 0) {
			bad += 1000000;
		}
		if (is_child) {
			long wrong = work(i + 1, 24);
			call(SYS_exit, wrong > 99 ? 99 : wrong, 0, 0, 0, 0, 0);
		}
		if (i >= AT_ONCE - 1) {
			call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
			bad += (status >> 8 & 255) + (status & 127) * 1000;
		}
	}
	report("UVM-INIT wrong in all: ", bad);
	end();
}
