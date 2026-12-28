/*
 * test_interp [ROUNDS [SEED]]: arm64/interp.c against the Intel processor that this runs on. Random instructions with random registers and
 * memory run natively and in the interpreter; registers, the flags that Intel defines and the memory have to be the same afterwards.
 */
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <ucontext.h>
#include "../arm64/interp.h"

#define ROOM 4096
#define FLAGS 0x8d5u	/* CF PF AF ZF SF OF, without DF */
enum { CF = 1, PF = 4, AF = 0x10, ZF = 0x40, SF = 0x80, OF = 0x800 };

struct regs {
	uint64_t gpr[16], flags;
	uint8_t xmm[16][16];
};

static struct regs *in, *out;
static uint8_t *code, *memory, before[2][ROOM], native[2][ROOM];
static sigjmp_buf back;
static volatile bool running;
static uint64_t seed = 1;

static uint64_t
any(void)
{
	seed ^= seed << 13, seed ^= seed >> 7, seed ^= seed << 17;
	return seed * 0x2545f4914f6cdd1dull;
}

static unsigned pick(unsigned n) { return (unsigned)(any() >> 33) % n; }

#define ONE(n, a, b, c) "	" a #n b #n c "\n"
#define XMM(a, b, c) ONE(0, a, b, c) ONE(1, a, b, c) ONE(2, a, b, c) ONE(3, a, b, c) ONE(4, a, b, c) ONE(5, a, b, c) ONE(6, a, b, c) ONE(7, a, b, c) \
	ONE(8, a, b, c) ONE(9, a, b, c) ONE(10, a, b, c) ONE(11, a, b, c) ONE(12, a, b, c) ONE(13, a, b, c) ONE(14, a, b, c) ONE(15, a, b, c)

/* native: saves the caller's registers, loads IN's, runs CODE's instruction, which jumps back here, and stores OUT's. */
__asm__(
"	.text\n"
"run_native:\n"
"	push %rbx; push %rbp; push %r12; push %r13; push %r14; push %r15\n"
"	mov %rsp, kept_sp(%rip)\n"
"	mov in(%rip), %rax\n"
XMM("movdqu 136+16*", "(%rax), %xmm", "")
"	mov 8(%rax), %rcx; mov 16(%rax), %rdx; mov 24(%rax), %rbx; mov 40(%rax), %rbp; mov 48(%rax), %rsi; mov 56(%rax), %rdi\n"
"	mov 64(%rax), %r8; mov 72(%rax), %r9; mov 80(%rax), %r10; mov 88(%rax), %r11\n"
"	mov 96(%rax), %r12; mov 104(%rax), %r13; mov 112(%rax), %r14; mov 120(%rax), %r15\n"
"	pushq 128(%rax); popfq\n"
"	mov 32(%rax), %rsp\n"
"	mov (%rax), %rax\n"
"	jmp *code(%rip)\n"
"over_native:\n"
"	mov %rax, kept_ax(%rip)\n"
"	mov %rsp, kept_guest(%rip)\n"
"	mov kept_sp(%rip), %rsp\n"
"	pushfq\n"
"	mov out(%rip), %rax\n"
"	popq 128(%rax)\n"
"	mov %rcx, 8(%rax); mov %rdx, 16(%rax); mov %rbx, 24(%rax); mov %rbp, 40(%rax); mov %rsi, 48(%rax); mov %rdi, 56(%rax)\n"
"	mov %r8, 64(%rax); mov %r9, 72(%rax); mov %r10, 80(%rax); mov %r11, 88(%rax)\n"
"	mov %r12, 96(%rax); mov %r13, 104(%rax); mov %r14, 112(%rax); mov %r15, 120(%rax)\n"
"	mov kept_ax(%rip), %rcx; mov %rcx, (%rax)\n"
"	mov kept_guest(%rip), %rcx; mov %rcx, 32(%rax)\n"
XMM("movdqu %xmm", ", 136+16*", "(%rax)")
"	cld\n"
"	pop %r15; pop %r14; pop %r13; pop %r12; pop %rbp; pop %rbx\n"
"	ret\n"
"	.local kept_sp, kept_ax, kept_guest\n"
"	.comm kept_sp, 8; .comm kept_ax, 8; .comm kept_guest, 8\n"
);
void run_native(void);
extern char over_native[];

static void
broke(int sig, siginfo_t *info, void *context)
{
	(void)info, (void)context;
	if (!running)
		abort();
	siglongjmp(back, sig);
}

static void *
ours(void *arg, uint64_t gpa, uint32_t n)
{
	(void)arg;
	if (gpa - (uint64_t)memory <= ROOM - n || gpa - (uint64_t)code <= ROOM - n)
		return ((void *)gpa);
	return (NULL);
}

static bool outside;
static void written(void *arg, uint64_t gpa, uint32_t n) { (void)arg, (void)gpa, (void)n; }
static void device(void *arg, uint64_t gpa, bool write, uint32_t n, uint64_t *v) { (void)arg, (void)gpa, (void)write, (void)n, (void)v; outside = true; }

/* Writes a random instruction to P; UNDEFINED gets the flags that Intel leaves open after it. */
static unsigned
make(uint8_t *p, uint32_t *undefined)
{
	static const uint8_t two[] = { 0xa3, 0xab, 0xb3, 0xbb, 0xba, 0xa4, 0xa5, 0xac, 0xad, 0xaf, 0xb0, 0xb1, 0xb6, 0xb7, 0xbe, 0xbf, 0xbc, 0xbd, 0xb8, 0xc0, 0xc1, 0xc7, 0xc8, 0x40, 0x90,
		0x10, 0x11, 0x28, 0x29, 0x6f, 0x7f, 0x6e, 0x7e, 0xd6 };
	static const uint8_t strings[] = { 0xa4, 0xa5, 0xa6, 0xa7, 0xaa, 0xab, 0xac, 0xad, 0xae, 0xaf };
	unsigned n = 0, imm = 0, kind = pick(16), op;
	bool op16 = pick(4) == 0, rm = true;
	uint8_t rex = pick(2) ? 0x40 | pick(16) : 0;
	int reg = -1;
	uint32_t left = 0;

	if (op16)
		p[n++] = 0x66;
	unsigned prefix = n;
	p[n++] = rex;
	if (kind < 3) {
		op = pick(8) << 3 | pick(6), rm = (op & 7) < 4, imm = (op & 7) == 4 ? 1 : (op & 7) == 5 ? 4 : 0;
		left = (op >> 3) == 1 || (op >> 3) == 4 || (op >> 3) == 6 ? AF : 0;
	} else if (kind == 3) {
		op = (uint8_t[]){ 0x80, 0x81, 0x83 }[pick(3)], imm = op == 0x81 ? 4 : 1, reg = (int)pick(8), left = reg == 1 || reg == 4 || reg == 6 ? AF : 0;
	} else if (kind == 4) {
		op = 0x84 + pick(8), left = op < 0x86 ? AF : 0;
	} else if (kind == 5) {
		op = (uint8_t[]){ 0xc6, 0xc7, 0x8d, 0x63, 0x69, 0x6b }[pick(6)], imm = op == 0xc6 || op == 0x6b ? 1 : op == 0xc7 || op == 0x69 ? 4 : 0;
		if (op < 0x80 && op != 0x63)
			left = SF | ZF | AF | PF;
		if (op >= 0xc6)
			reg = 0;
	} else if (kind == 6) {
		op = 0xf6 + pick(2), reg = (int)pick(8), imm = reg > 1 ? 0 : op == 0xf6 ? 1 : 4;
		left = reg < 2 ? AF : reg == 4 || reg == 5 ? SF | ZF | AF | PF : reg > 5 ? FLAGS : 0;
	} else if (kind == 7) {
		op = 0xfe + pick(2), reg = (int)pick(op == 0xfe ? 2 : 2) | (op == 0xff && pick(4) == 0 ? 6 : 0);
		if (reg == 7)
			reg = 6;
	} else if (kind == 8 || kind == 9) {
		op = (uint8_t[]){ 0xc0, 0xc1, 0xd0, 0xd1, 0xd2, 0xd3 }[pick(6)], reg = (int)pick(8), imm = op < 0xd0, left = op == 0xd0 || op == 0xd1 ? AF : AF | OF;
	} else if (kind == 10) {
		static const uint8_t plain[] = { 0x98, 0x99, 0xf5, 0xf8, 0xf9, 0x9e, 0x9f, 0x90, 0x91, 0x95, 0x50, 0x53, 0x57, 0x58, 0x5b, 0x5f, 0x9c, 0x68, 0x6a, 0xb0, 0xb4, 0xb8, 0xbf, 0xa8, 0xa9, 0xc9 };
		op = plain[pick(sizeof(plain))], rm = false;
		imm = op == 0x68 || op == 0xa9 ? 4 : op == 0x6a || op == 0xb0 || op == 0xb4 || op == 0xa8 ? 1 : 0;
		if (op == 0xb8 || op == 0xbf)
			imm = rex & 8 ? 8 : 4;
		left = (op & 0xfe) == 0xa8 ? AF : 0;
	} else if (kind == 11) {
		op = strings[pick(sizeof(strings))], rm = false;
		if (pick(2)) {
			p[prefix] = pick(2) ? 0xf3 : 0xf2;
			prefix = n;
			p[n++] = rex;
		}
	} else {
		op = two[pick(sizeof(two))];
		if (op == 0xb8) {
			p[prefix] = 0xf3, prefix = n, p[n++] = rex;
		} else if (op == 0x10 || op == 0x11) {
			unsigned r = pick(3);
			if (r && !op16)
				p[prefix] = r == 1 ? 0xf3 : 0xf2, prefix = n, p[n++] = rex;
		} else if ((op == 0x6f || op == 0x7f || op == 0x6e || op == 0x7e || op == 0xd6) && !op16) {
			p[prefix] = 0x66, prefix = n, p[n++] = rex, op16 = true;
		}
		if ((op & 0xf6) == 0xa4 && op16)	/* a count above 16 has no defined result */
			op = 0xaf;
		if (op == 0x40 || op == 0x90)
			op |= pick(16);
		if (op == 0xc8)
			op |= pick(8), rm = false, op16 = op16 && 0;
		if (op == 0xba)
			reg = 4 + (int)pick(4);
		if (op == 0xc7)
			reg = 1;
		imm = op == 0xba || op == 0xa4 || op == 0xac;
		left = op == 0xa3 || op == 0xab || op == 0xb3 || op == 0xbb || op == 0xba ? OF | SF | AF | PF : op == 0xa4 || op == 0xa5 || op == 0xac || op == 0xad ? AF | OF :
		    op == 0xaf ? SF | ZF | AF | PF : op == 0xbc || op == 0xbd ? CF | OF | SF | AF | PF : 0;
		if (!rex)
			memmove(p + prefix, p + prefix + 1, n - prefix), n--, prefix = 99;
		p[n++] = 0x0f;
	}
	if (!rex && prefix != 99)
		memmove(p + prefix, p + prefix + 1, n - prefix), n--;
	p[n++] = (uint8_t)op;
	if (rm) {
		unsigned mod = pick(3) ? 3 : 1 + pick(2), r = reg < 0 ? pick(8) : (unsigned)reg, m = pick(8);
		if (p[n - 1] == 0x8d || p[n - 1] == 0xc7)
			mod = p[n - 1] == 0x8d || r == 1 ? 1 : mod;
		p[n++] = (uint8_t)(mod << 6 | r << 3 | m);
		if (mod != 3 && m == 4)
			p[n++] = (uint8_t)(pick(3) << 6 | 4 << 3 | pick(8));
		if (mod == 1)
			p[n++] = (uint8_t)any();
		if (mod == 2) {
			int32_t d = (int32_t)pick(512) - 256;
			memcpy(p + n, &d, 4), n += 4;
		}
	}
	if (imm == 4 && op16 && !(rex & 8))
		imm = 2;

	for (unsigned i = 0; i < imm; i++)
		p[n++] = (uint8_t)any();
	*undefined = left;
	return (n);
}

int
main(int argc, char **argv)
{
	static long round, ran, faults, bad, given_up;
	long rounds = argc > 1 ? atol(argv[1]) : 2000000;
	struct sigaction a = { .sa_sigaction = broke, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_NODEFER };
	stack_t stack = { .ss_sp = malloc(1 << 16), .ss_size = 1 << 16 };
	const struct x86_env env = { .memory = ours, .written = written, .device = device };

	seed = argc > 2 ? strtoull(argv[2], NULL, 0) : 1;
	sigaltstack(&stack, NULL);
	for (int i = 0; i < 5; i++)
		sigaction((int[]){ SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGTRAP }[i], &a, NULL);
	code = mmap((void *)0x10000000, ROOM, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
	memory = mmap((void *)0x20000000, ROOM, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
	in = calloc(1, sizeof(*in)), out = calloc(1, sizeof(*out));
	for (; round < rounds && bad < 20; round++) {
		uint32_t undefined;
		unsigned n = make(code, &undefined);
		uint8_t *j = code + n;
		volatile int how;

		memcpy(j, "\xff\x25\0\0\0\0", 6);
		memcpy(j + 6, &(void *){ over_native }, 8);
		for (int i = 0; i < 512; i++)
			((uint64_t *)memory)[i] = pick(4) ? any() : any() >> pick(64);
		memcpy(before[0], memory, ROOM), memcpy(before[1], code, ROOM);
		for (int i = 0; i < 16; i++)
			in->gpr[i] = pick(2) ? (uint64_t)memory + 1024 + pick(2048) : pick(3) ? any() >> pick(64) : pick(5) - 2ull;
		in->gpr[X_RCX] = pick(3) ? pick(300) : in->gpr[X_RCX];
		in->gpr[X_RSP] = (uint64_t)memory + 2048 + 8 * pick(16);
		in->flags = 0x202 | (any() & FLAGS) | (pick(8) == 0 ? 0x400 : 0);
		for (int i = 0; i < 256; i++)
			((uint8_t *)in->xmm)[i] = (uint8_t)any();
		running = true;
		if ((how = sigsetjmp(back, 1)) == 0)
			run_native();
		running = false;
		__asm__ volatile("cld");
		memcpy(native[0], memory, ROOM), memcpy(native[1], code, ROOM);
		memcpy(memory, before[0], ROOM), memcpy(code, before[1], ROOM);

		struct x86_state s = { .rip = (uint64_t)code, .rflags = in->flags, .cr0 = 0x33, .cr4 = 0x620, .efer = 0xd00, .cpl = 0, .mxcsr = 0x1f80 };
		for (int i = 0; i < X_SEGS; i++)
			s.seg[i] = (struct x86_seg){ .sel = 8, .limit = ~0u, .access = i == X_CS ? 0xa09b : 0xc093 };
		memcpy(s.gpr, in->gpr, sizeof(s.gpr));
		memcpy(s.xmm, in->xmm, sizeof(s.xmm));
		outside = false;
		enum x86_result r = X86_OK;
		for (int step = 0; r == X86_OK && s.rip == (uint64_t)code && step < 100000 && !outside; step++)
			r = x86_step(&s, &env);
		if (outside || how != 0) {
			faults++;
			if (how != 0 && r == X86_OK && !outside) {
				bad++;
				printf("round %ld: signal %d natively, but it runs in the interpreter:", round, how);
				for (unsigned i = 0; i < n; i++) printf(" %02x", code[i]);
				printf("\n");
			}
			continue;
		}
		if (r == X86_UNKNOWN) {
			given_up++;
			if (given_up < 10) {
				printf("not known:");
				for (unsigned i = 0; i < n; i++) printf(" %02x", code[i]);
				printf("\n");
			}
			continue;
		}
		ran++;
		uint32_t look = FLAGS & ~undefined;
		bool same = r == X86_OK && s.rip == (uint64_t)code + n && memcmp(s.gpr, out->gpr, sizeof(s.gpr)) == 0 && ((s.rflags ^ out->flags) & look) == 0 &&
		    memcmp(s.xmm, out->xmm, sizeof(s.xmm)) == 0 && memcmp(memory, native[0], ROOM) == 0 && memcmp(code, native[1], ROOM) == 0;
		if (same)
			continue;
		bad++;
		printf("round %ld, result %d:", round, r);
		for (unsigned i = 0; i < n; i++) printf(" %02x", code[i]);
		printf("\n  flags %#llx: native %#llx, ours %#llx, open %#x\n", (long long)in->flags, (long long)(out->flags & FLAGS), (long long)(s.rflags & FLAGS), undefined);
		for (int i = 0; i < 16; i++)
			if (s.gpr[i] != out->gpr[i])
				printf("  r%d %#llx: native %#llx, ours %#llx\n", i, (long long)in->gpr[i], (long long)out->gpr[i], (long long)s.gpr[i]);
		for (int i = 0; i < ROOM; i++)
			if (memory[i] != native[0][i]) {
				printf("  memory +%d: native %02x, ours %02x\n", i, native[0][i], memory[i]);
				break;
			}
	}
	printf("%ld instructions alike or not looked at: %ld compared, %ld that fault or leave the memory, %ld unknown to the interpreter, %ld wrong\n", rounds, ran, faults, given_up, bad);
	return (bad != 0);
}
