/*
 * Programs of apart.py that several processes have at the same time, each at other addresses, as macOS gives them out: what they compute must not depend on it. On an
 * Intel Linux this prints what each seed gives, for apart-expected.h; as process 1 it compares.
 */
#ifdef __linux__
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#else
#include "xnu.h"
static const uint64_t expected[] = {
#include "apart-expected.h"
};
enum { PRIVATE = 2, FIXED = 0x10, ANON = 0x1000, MACH_REPLY_PORT = 26, MACH_TASK_SELF = 28, MACH_MSG = 31, MACH_VM_REMAP = 4813 };

static long
trap(long n, long a, long b, long c, long d, long e, long f)
{
	long ret;
	register long r10 __asm__("r10") = d;
	register long r8 __asm__("r8") = e;
	register long r9 __asm__("r9") = f;

	__asm__ volatile("syscall" : "=a"(ret), "+d"(c), "+r"(r10), "+r"(r8), "+r"(r9) : "a"(0x1000000 | n), "D"(a), "S"(b) : "rcx", "r11", "memory", "cc");
	return ret;
}

/* The program's own pages once more at another address, in the same memory. */
static long
lies_at(char *to, const char *from, long size)
{
	static uint32_t task, reply;
	struct __attribute__((packed)) {
		uint32_t bits, size, remote, local, unused, id, descriptors, port, unused2;
		uint16_t unused3;
		uint8_t disposition, type;
		uint64_t ndr, at, bytes, mask;
		uint32_t flags;
		uint64_t from;
		uint32_t copy, inheritance;
		uint8_t room[64];
	} m = { 0 };

	if (!task)
		task = (uint32_t)trap(MACH_TASK_SELF, 0, 0, 0, 0, 0, 0), reply = (uint32_t)trap(MACH_REPLY_PORT, 0, 0, 0, 0, 0, 0);
	m.bits = 0x80000000 | 21 << 8 | 19;
	m.size = sizeof m - sizeof m.room;
	m.remote = m.port = task;
	m.local = reply;
	m.id = MACH_VM_REMAP;
	m.descriptors = 1;
	m.disposition = 19;
	m.ndr = 1ULL << 32;
	m.at = (uint64_t)to;
	m.bytes = size;
	m.from = (uint64_t)from;
	m.inheritance = 1;
	const long sent = trap(MACH_MSG, (long)&m, 3, m.size, sizeof m, reply, 0);
	return sent ? sent : *(uint32_t *)((char *)&m + 32);
}
#endif

enum { SEEDS = 24, DATA = 8192, PROCESSES = 24, AT_ONCE = 6, MOVES = 3 };
/* The programs as the Linux tools have made them, with where their code, their data and their functions begin. */
__asm__(".text\n.p2align 12\n_programs:\n.incbin \"apart.bin\"\n.p2align 12\n");
extern const char programs[] __asm__("_programs");
#include "apart-places.h"

static uint64_t
runs(int program, char *code, uint64_t *data, int seed)
{
	uint64_t sum = 0;

	for (int i = 0; i < DATA / 8; i++)
		data[i] = i * 0x9E3779B97F4A7C15u + seed;
	for (int i = seed % 7; i < FUNCTIONS; i += 7) {
		uint64_t a = i * 0x10001u + seed, c = sum, d = 3, s = 5, r8 = 8, r9 = 9, r10 = 10, r11 = 11, f = (uint64_t)(code + ((const int *)(programs + entries[program]))[i]);
		register uint64_t e8 __asm__("r8") = r8, e9 __asm__("r9") = r9, e10 __asm__("r10") = r10, e11 __asm__("r11") = r11;
		__asm__ volatile("pxor %%xmm0, %%xmm0\n\tpxor %%xmm1, %%xmm1\n\tsubq $256, %%rsp\n\tcall *%%rdi\n\taddq $256, %%rsp"
		    : "+a"(a), "+c"(c), "+d"(d), "+S"(s), "+D"(f), "+r"(e8), "+r"(e9), "+r"(e10), "+r"(e11) : : "memory", "cc", "xmm0", "xmm1");
		sum = (sum ^ a) * 0x9E3779B97F4A7C15u + (c ^ d ^ s ^ e8 ^ e9 ^ e10 ^ e11);
		sum ^= sum >> 29;
	}
	for (int i = 0; i < DATA / 8; i++)
		sum = (sum ^ data[i]) * 0x9E3779B97F4A7C15u, sum ^= sum >> 31;
	return sum;
}

#ifdef __linux__
int
main(void)
{
	for (int k = 0; k < PROGRAMS; k++) {
		const long size = written[k] - blob[k];
		char *code = mmap(NULL, size + DATA, 7, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
		memcpy(code, programs + blob[k], size);
		for (int seed = 0; seed < SEEDS; seed++)
			printf("0x%llx,\n", (unsigned long long)runs(k, code, (uint64_t *)(code + size), seed));
	}
	return 0;
}
#else
static long
child(uint32_t number, uint32_t draw)
{
	long wrong = 0;

	for (int move = 0; move < MOVES; move++) {
		char *at[PROGRAMS] = { 0 }, *room = (char *)0x110000000 + (draw >> 8 & 0x7fff) * 4096L;
		for (int n = 0; n < PROGRAMS; n++) { /* some of them, each a few pages behind the one before */
			const int i = (n * 3 + number) % PROGRAMS;
			const long size = written[i] - blob[i];
			draw = draw * 1664525 + 1013904223;
			if (n > 1 && draw >> 30 == 0)
				continue;
			at[i] = room + (draw >> 8 & 7) * 4096L;
			room = at[i] + size + DATA;
			if (lies_at(at[i], programs + blob[i], size) || call(SYS_mmap, (long)at[i] + size, DATA, 3, PRIVATE | FIXED | ANON, -1, 0) != (long)at[i] + size)
				return 150;
		}
		for (int turn = 0; turn < 2 * PROGRAMS; turn++) {
			const int seed = (number + move * 5 + turn) % SEEDS, i = turn % PROGRAMS;
			wrong += at[i] && runs(i, at[i], (uint64_t *)(at[i] + (written[i] - blob[i])), seed) != expected[i * SEEDS + seed];
		}
		if (number % 3 == 0)
			for (int i = 0; i < PROGRAMS; i++)
				at[i] && call(SYS_munmap, (long)at[i], written[i] - blob[i] + DATA, 0, 0, 0, 0);
	}
	return wrong;
}

__attribute__((noreturn, used)) static void
run(void)
{
	long status = 0, wrong = 0, going = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	for (uint32_t n = 0; n < PROCESSES || going;) {
		if (n < PROCESSES && going < AT_ONCE) {
			int is_child = 0;
			fork_self(&is_child);
			if (is_child) {
				wrong = child(n, n * 77777 + 1);
				call(SYS_exit, wrong > 200 ? 200 : wrong, 0, 0, 0, 0, 0);
			}
			n++, going++;
			continue;
		}
		call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
		wrong += (status >> 8 & 255) + (status & 127) * 1000;
		going--;
	}
	report("UVM-INIT wrong in all: ", wrong);
	end();
}
#endif
