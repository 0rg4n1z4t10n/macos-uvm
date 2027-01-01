/* Process 1 whose children run the same pages of code at the same addresses and change them under their own feet: other memory at the address, other bytes in it,
 * another page behind a call or a return. Whether each of them still runs what it has mapped. Mach calls as 10.9's kernel takes them. */
#include "xnu.h"

#define PAGE 4096L
#define AT ((char *)0x200000000)
enum { CALLS_100, CALLS_200, GIVES_1, GIVES_2, BACK_10, BACK_20, PAGES };

/* A page that calls the next one and adds to what it gives, twice; one that gives a number, twice; one that calls its argument and gives a number after that, twice. */
#define CALLS(n) "\t.p2align 12\n0:\tsubq $8, %rsp\n\tcall 0b+4096\n\taddq $" #n ", %rax\n\taddq $8, %rsp\n\tret\n"
#define GIVES(n) "\t.p2align 12\n\tmovl $" #n ", %eax\n\tret\n"
#define BACK(n) "\t.p2align 12\n\tsubq $8, %rsp\n\tcall *%rdi\n\tmovl $" #n ", %eax\n\taddq $8, %rsp\n\tret\n"
__asm__ (".text\n\t.p2align 12\n_pages:\n" CALLS(100) CALLS(200) GIVES(1) GIVES(2) BACK(10) BACK(20) "\t.p2align 12\n\tnop\n");
extern char pages[];

typedef long (*Code)(void (*)(void));
static char *made;
static int wrong;

static long
mach(long n, long a, long b, long c, long d, long e)
{
	long ret;
	register long r10 __asm__ ("r10") = d;
	register long r8 __asm__ ("r8") = e;
	register long r9 __asm__ ("r9") = 0;

	__asm__ volatile ("subq $32, %%rsp; movq $0, 8(%%rsp); syscall; addq $32, %%rsp" : "=a" (ret), "+d" (c), "+r" (r10), "+r" (r8), "+r" (r9)
	    : "a" (0x1000000 | n), "D" (a), "S" (b) : "rcx", "r11", "memory", "cc");
	return ret;
}

static unsigned task, answers;
#pragma pack(push, 4)
static struct {
	unsigned bits, size, to, from, voucher, id, count, name, unused, kind, ndr[2];
	uint64_t at, bytes, mask;
	unsigned flags;
	uint64_t source;
	unsigned copy, inherit;
} ask;
static struct {
	unsigned head[6], ndr[2];
	int code;
	unsigned rest[40];
} answer;
#pragma pack(pop)

/* mach_vm_remap: the same memory at a second address, in this process alone. */
static void
put(long where, long page)
{
	if (task == 0) {
		task = mach(28, 0, 0, 0, 0, 0);
		answers = mach(26, 0, 0, 0, 0, 0);
	}
	ask = (__typeof__(ask)){0x80001513, sizeof(ask), task, answers, 0, 4813, 1, task, 0, 19u << 16, {0, 1},
	    (uint64_t)AT + where * PAGE, PAGE, 0, 0x4000, (uint64_t)made + page * PAGE, 0, 1};
	if (mach(31, (long)&ask, 3, sizeof(ask), sizeof(answer), answers) != 0 || answer.code != 0) {
		wrong += 1000;
	}
}

static void
expect(long got, long want)
{
	wrong += got != want;
}

static void change_10(void) { put(0, BACK_20); }
static void change_20(void) { put(0, BACK_10); }

static void
work(long n, int rounds)
{
	Code first = (Code)AT, second = (Code)(AT + PAGE), own = (Code)(AT + 4 * PAGE);

	for (int i = 0; i < rounds; i++) {
		long a = (n + i) & 1, b = (n >> 1 ^ i >> 1) & 1;
		put(0, CALLS_100 + a);
		put(1, GIVES_1 + b);
		for (int k = 0; k < 3; k++) {
			expect(first(0), 100 + 100 * a + 1 + b);
		}
		put(1, GIVES_2 - b);
		expect(first(0), 100 + 100 * a + 2 - b);
		put(0, BACK_10);
		expect(first(change_10), 20);
		expect(first(change_20), 10);
		put(1, GIVES_1);
		expect(second(0), 1);
		if (i == 0) {
			expect(own(0), 1);
		}
		if (n) {
			AT[4 * PAGE + 1] = 40 + n + i;
			expect(own(0), 40 + n + i);
		}
		if (i % 8 == 7) {
			pause_ms(1);
		}
	}
}

__attribute__((noreturn, used)) static void
run(void)
{
	long bad = 0, status = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	made = (char *)call(SYS_mmap, (long)AT + 0x100000, PAGES * PAGE, 7, 0x1011, -1, 0);
	for (int i = 0; i < PAGES * PAGE; i++) {
		made[i] = pages[i];
	}
	call(SYS_mmap, (long)AT + 4 * PAGE, PAGE, 7, 0x1012, -1, 0);
	for (int i = 0; i < 6; i++) {
		AT[4 * PAGE + i] = pages[GIVES_1 * PAGE + i];
	}
	work(0, 8);
	report("UVM-INIT wrong in the first process: ", wrong);
	bad = wrong;
	for (int i = 0; i < 28; i++) {
		int is_child = 0;
		if (i < 24 && fork_self(&is_child) < 0) {
			bad += 1000000;
		}
		if (is_child) {
			wrong = 0;
			task = 0;
			work(i, 16);
			call(SYS_exit, wrong > 99 ? 99 : wrong, 0, 0, 0, 0, 0);
		}
		if (i >= 4) {
			call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
			bad += (status >> 8 & 255) + (status & 127) * 1000;
		}
	}
	report("UVM-INIT wrong in all: ", bad);
	end();
}
