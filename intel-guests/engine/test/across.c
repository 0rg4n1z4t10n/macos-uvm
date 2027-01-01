/* Process 1 and 8 children that run through 600 pages of code, from each into the next by a call or a jump, in two copies 64 MB apart, where the engine keeps one tag for
 * both, and through 300 pages where an instruction lies across each page's end. Each child changes pages of its own while it runs, and takes them away and puts them back. */
#include "xnu.h"

enum { PAGES = 600, ENDS = 300, CHILDREN = 8, AT_ONCE = 4 };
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

/* From the end of one page into the next: add $number, %eax, whose five bytes begin 1 to 5 bytes before the end. A page jumps from its beginning to its end. */
#define SPAN (AT + 3 * FAR)
static unsigned char *across(int i) { return SPAN + (i + 1) * PAGE - 1 - i % 5; }

static void
lay_span(int i)
{
	unsigned char *at = SPAN + i * PAGE;
	int k = i == 0 ? 0 : 4 - (i - 1) % 5;

	if (i == ENDS) {
		at[k] = 0xc3;
		return;
	}
	if (i == 0) {
		at[k++] = 0x8d;
		at[k++] = 0x07;
	}
	at[k] = 0xe9;
	*(int *)(at + k + 1) = (int)(across(i) - (at + k + 5));
}

static void
put_span(int i, unsigned number)
{
	across(i)[0] = 0x05;
	*(unsigned *)(across(i) + 1) = number;
}

static long
span(int me, int rounds)
{
	unsigned sum = 0;
	long wrong = 0;
	int (*run)(int) = (int (*)(int))SPAN;

	for (int i = 0; i < ENDS; i++) {
		sum += (unsigned)(i * 11 + 3);
	}
	for (int round = 0; round < rounds; round++) {
		int i = (me * 77 + round * 41) % ENDS;
		wrong += (unsigned)run(round) != sum + (unsigned)round;
		if (!me) {
			continue;
		}
		put_span(i, *(unsigned *)(across(i) + 1) + (unsigned)me * 0x10203);
		sum += (unsigned)me * 0x10203;
		wrong += (unsigned)run(1) != sum + 1;
		if (round % 3 == 2) {
			unsigned before = i ? *(unsigned *)(across(i - 1) + 1) : 0, after = *(unsigned *)(across(i) + 1);
			call(SYS_mmap, (long)(SPAN + i * PAGE), PAGE, 7, 0x1012, -1, 0);
			lay_span(i);
			if (i) {
				put_span(i - 1, before + 5);
				sum += 5;
			}
			put_span(i, after + 9);
			sum += 9;
			wrong += (unsigned)run(2) != sum + 2;
		}
	}
	return wrong;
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
	call(SYS_mmap, (long)SPAN, (ENDS + 1) * PAGE, 7, 0x1012, -1, 0);
	for (int i = 0; i <= ENDS; i++) {
		lay_span(i);
	}
	for (int i = 0; i < ENDS; i++) {
		put_span(i, (unsigned)(i * 11 + 3));
	}
	bad = work(0, 2) + span(0, 2);
	report("UVM-INIT wrong in the first process: ", bad);
	for (int i = 0; i < CHILDREN + AT_ONCE - 1; i++) {
		int is_child = 0;
		if (i < CHILDREN && fork_self(&is_child) < 0) {
			bad += 1000000;
		}
		if (is_child) {
			long wrong = work(i + 1, 4) + span(i + 1, 6);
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
