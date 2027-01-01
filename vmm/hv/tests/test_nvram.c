/* nvram.h's code called as macOS calls it, on an x86-64 processor. */
#include <stdio.h>
#include <sys/mman.h>
#include <xhyve/firmware/nvram.h>
#include "check.h"

#ifdef __x86_64__
typedef uint64_t (__attribute__((ms_abi)) *get_t)(const uint16_t *, const uint8_t *, uint32_t *, uint64_t *, void *);
typedef uint64_t (__attribute__((ms_abi)) *next_t)(uint64_t *, uint16_t *, uint8_t *);
#endif

int
main(void)
{
	uint8_t *page = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	CHECK(!nvram_put(page, 4096, "novalue") && !nvram_put(page, 4096, "=x") && !nvram_put(page, 250, "prev-lang:kbd=en-US:0"));
	CHECK(nvram_put(page, 4096, "prev-lang:kbd=en-US:0"));
#ifdef __x86_64__
	CHECK(mprotect(page, 4096, PROT_READ | PROT_EXEC) == 0);
	get_t get = (get_t)(void *)(page + NVRAM_GET);
	next_t next = (next_t)(void *)(page + NVRAM_NEXT);
	const uint64_t none = 1ull << 63 | 14, small = 1ull << 63 | 5;
	uint16_t name[64] = {0};
	uint8_t guid[16] = {0}, other[16] = {0};
	char data[16] = "";
	uint32_t attributes = 0;
	uint64_t n = 4;

	CHECK(next(&n, name, guid) == small && n == 28 && name[0] == 0);
	n = sizeof(name);
	CHECK(next(&n, name, guid) == 0 && n == 28 && name[0] == 'p' && name[12] == 'd' && name[13] == 0 && guid[0] == 0x10 && guid[15] == 0x82);
	n = 3;
	CHECK(get(name, guid, &attributes, &n, data) == small && n == 7 && data[0] == 0 && attributes == 0);
	n = sizeof(data);
	CHECK(get(name, guid, &attributes, &n, data) == 0 && n == 7 && strcmp(data, "en-US:0") == 0 && attributes == 7);
	n = 7;
	CHECK(get(name, guid, NULL, &n, data) == 0 && n == 7);
	CHECK(get(name, other, NULL, &n, data) == none);
	n = sizeof(name);
	CHECK(next(&n, name, guid) == none);
	name[4] = 'x';
	CHECK(get(name, guid, NULL, &n, data) == none);
#endif
	puts("test_nvram: ok");
	return (0);
}
