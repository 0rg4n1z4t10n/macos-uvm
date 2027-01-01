/* Process 1 whose children take much memory and end, so that their page tables become its own data: it fills new pages 32 bytes at a time and looks at them. */
#include "xnu.h"

enum { ROUNDS = 6, TABLES = 100, PAGES = 24000 };

static inline void
fill(unsigned char *at, unsigned char value)
{
	for (int i = 0; i < 4096; i += 32)
		__asm__ volatile("vmovd %1, %%xmm0; vpbroadcastb %%xmm0, %%ymm0; vmovups %%ymm0, (%0); vzeroupper" ::"r"(at + i), "r"((unsigned)value) : "xmm0", "memory");
}

static unsigned char *
memory(long size)
{
	return (unsigned char *)call(SYS_mmap, 0, size, 3, 0x1002, -1, 0);
}

__attribute__((noreturn, used)) static void
run(void)
{
	long wrong = 0, status = 0, child[2] = {0, 0};

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	say("UVM-INIT hello from process 1\n");
	for (int round = 0; round < ROUNDS; round++) {
		for (int n = 0; n < 2; n++) {
			int is_child;
			child[n] = fork_self(&is_child);
			if (is_child) {
				for (int t = 0; t < TABLES; t++) {
					unsigned char *at = memory(4 << 20);
					for (int page = 0; page < 1024; page += 128)
						at[page * 4096] = 1;
				}
				call(SYS_exit, 0, 0, 0, 0, 0, 0);
			}
		}
		if (round & 1)
			for (int n = 0; n < 2; n++)
				call(SYS_wait4, child[n], (long)&status, 0, 0, 0, 0);
		unsigned char *at = memory(PAGES * 4096L);
		for (int page = 0; page < PAGES; page++)
			fill(at + page * 4096L, (unsigned char)(page + round));
		for (int page = 0; page < PAGES; page++)
			for (int i = 0; i < 4096; i += 512)
				wrong += at[page * 4096L + i] != (unsigned char)(page + round);
		call(SYS_munmap, (long)at, PAGES * 4096L, 0, 0, 0, 0);
		if (!(round & 1))
			for (int n = 0; n < 2; n++)
				call(SYS_wait4, child[n], (long)&status, 0, 0, 0, 0);
	}
	report("UVM-INIT wrong: ", wrong);
	end();
}
