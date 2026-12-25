/* firmware/ready.c: what one start keeps comes back for the same key, privately, and for nothing else. */
#include "check.h"
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xhyve/firmware/ready.h>
#include <xhyve/vmm/vmm_mem.h>

#define RAM (4u << 20)
#define PAGE_SIZE_4K 4096
#define FILE_NAME "/tmp/test_ready.bin"

static int maps;

int
vmm_mem_file(uint64_t gpa, void *object, size_t size, int fd, off_t offset)
{
	(void)gpa;
	maps++;
	return mmap(object, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, offset) == MAP_FAILED ? -1 : 0;
}

static uint8_t *
ram(void)
{
	uint8_t *p = mmap(NULL, RAM, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	CHECK(p != MAP_FAILED);
	return p;
}

int
main(void)
{
	struct ready what = {.gpa = 0x100000, .size = 0x123000, .header = 0xffffff8000200000, .clock_later = 1}, got = {0};
	uint8_t *a = ram(), *b = ram(), *c = ram();
	char *long_key = malloc(5000);

	unlink(FILE_NAME);
	CHECK(!ready_map(FILE_NAME, "key", b, RAM, &got));
	for (uint32_t i = 0; i < RAM; i++)
		a[i] = (i >> 16) % 3 == 0 ? 0 : (uint8_t)(i * 7 + (i >> 12));
	ready_save(FILE_NAME, "key", a, &what);
	CHECK(!ready_map(FILE_NAME, "other key", b, RAM, &got) && !ready_map(FILE_NAME, "ke", b, RAM, &got));
	CHECK(!ready_map(FILE_NAME, "key", b, 0x200000, &got) && maps == 0);
	CHECK(ready_map(FILE_NAME, "key", b, RAM, &got) && maps == 1);
	CHECK(got.gpa == what.gpa && got.size == what.size && got.header == what.header && got.clock_later == 1);
	CHECK(memcmp(b + what.gpa, a + what.gpa, what.size) == 0);
	CHECK(b[what.gpa - 1] == 0 && b[what.gpa + what.size] == 0);
	memset(b + what.gpa, 0x55, what.size);
	CHECK(ready_map(FILE_NAME, "key", c, RAM, &got) && memcmp(c + what.gpa, a + what.gpa, what.size) == 0);

	/* a new key replaces the file, while the first start still uses the old one */
	ready_save(FILE_NAME, "new", b, &what);
	CHECK(!ready_map(FILE_NAME, "key", b, RAM, &got) && memcmp(c + what.gpa, a + what.gpa, what.size) == 0);
	CHECK(ready_map(FILE_NAME, "new", c, RAM, &got) && c[what.gpa + 5] == 0x55);

	/* read instead of mapped */
	setenv("UVM_VMM_READY_HOW", "read", 1);
	uint8_t *d = ram();
	int before = maps;
	CHECK(ready_map(FILE_NAME, "new", d, RAM, &got) && maps == before && memcmp(d + what.gpa, b + what.gpa, what.size) == 0);
	CHECK(d[what.gpa - 1] == 0 && d[what.gpa + what.size] == 0);
	unsetenv("UVM_VMM_READY_HOW");

	/* two writable pages, a read-only segment, a kext's header; nothing outside, whatever the header says */
	uint8_t *mh = d + 0x200000, *lc = mh + 32;
	uint32_t n = 4, seg[2] = {0x19, 72}, kext[2] = {0x80000035, 40}, rw = 3, ro = 1;
	uint64_t at = 0xffffff8000180010, length = PAGE_SIZE_4K;
	memset(mh, 0, 4096);
	memcpy(mh + 16, &n, 4);
	for (int i = 0; i < 3; i++, lc += 72) {
		memcpy(lc, seg, 8), memcpy(lc + 24, &at, 8), memcpy(lc + 32, &length, 8), memcpy(lc + 60, i == 1 ? &ro : &rw, 4);
		at = 0xffffff8000180000, length = i == 0 ? PAGE_SIZE_4K : ~0ull >> 1;
		if (i == 1)
			at = 0xffffff8000900000;
	}
	at = 0xffffff8000190000;
	memcpy(lc, kext, 8), memcpy(lc + 8, &at, 8);
	CHECK(ready_own(d, &what) == 3);
	n = ~0u;
	memcpy(mh + 16, &n, 4);
	CHECK(ready_own(d, &what) == 3);
	what.header = 0;
	CHECK(ready_own(d, &what) == 0);
	what.header = 0xffffff8000200000;

	/* a file that lost its end, and a key that is too long, count as none */
	CHECK(truncate(FILE_NAME, 0x100000) == 0 && !ready_map(FILE_NAME, "new", b, RAM, &got));
	unlink(FILE_NAME);
	memset(long_key, 'k', 4999);
	long_key[4999] = 0;
	ready_save(FILE_NAME, long_key, a, &what);
	CHECK(access(FILE_NAME, F_OK) != 0);
	puts("test_ready: ok");
	return 0;
}
