/* firmware/ready.c: what one start keeps comes back for the same key, privately, and for nothing else. */
#include "check.h"
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <xhyve/firmware/ready.h>
#include <xhyve/vmm/vmm_mem.h>

#define RAM (4u << 20)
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
	struct ready what = {.gpa = 0x100000, .size = 0x123000, .header = 0xffffff8000200000, .clock_later = 1, .commands_first = 1}, got = {0};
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
	CHECK(got.gpa == what.gpa && got.size == what.size && got.header == what.header && got.clock_later == 1 && got.commands_first == 1);
	CHECK(memcmp(b + what.gpa, a + what.gpa, what.size) == 0);
	CHECK(b[what.gpa - 1] == 0 && b[what.gpa + what.size] == 0);
	memset(b + what.gpa, 0x55, what.size);
	CHECK(ready_map(FILE_NAME, "key", c, RAM, &got) && memcmp(c + what.gpa, a + what.gpa, what.size) == 0);

	/* a new key replaces the file, while the first start still uses the old one */
	ready_save(FILE_NAME, "new", b, &what);
	CHECK(!ready_map(FILE_NAME, "key", b, RAM, &got) && memcmp(c + what.gpa, a + what.gpa, what.size) == 0);
	CHECK(ready_map(FILE_NAME, "new", c, RAM, &got) && c[what.gpa + 5] == 0x55);

	/* a file that lost its end, and a key that is too long, count as none */
	CHECK(truncate(FILE_NAME, 0x100000) == 0 && !ready_map(FILE_NAME, "new", b, RAM, &got));
	unlink(FILE_NAME);
	memset(long_key, 'k', 4999);
	long_key[4999] = 0;
	ready_save(FILE_NAME, long_key, a, &what);
	CHECK(access(FILE_NAME, F_OK) != 0);

	/* named by the key beside the collection or in a folder; only the files used last stay */
	char path[4096], again[4096], dir[] = "/tmp/test_ready.XXXXXX", kc[4200], link[4200];
	CHECK(mkdtemp(dir) != NULL);
	snprintf(kc, sizeof(kc), "%s/boot.kc", dir);
	snprintf(link, sizeof(link), "/tmp/test_ready-link.kc");
	FILE *k = fopen(kc, "w");
	CHECK(k != NULL && fclose(k) == 0);
	unlink(link);
	CHECK(symlink(kc, link) == 0);
	CHECK(ready_path("1", link, "a", path, sizeof(path)) && strncmp(path, dir, strlen(dir)) == 0 && strstr(path, "/ready-") != NULL);
	CHECK(ready_path("1", kc, "a", again, sizeof(again)) && strcmp(path, again) == 0);
	CHECK(ready_path("1", kc, "b", again, sizeof(again)) && strcmp(path, again) != 0);
	snprintf(kc, sizeof(kc), "%s/", dir);
	CHECK(ready_path(kc, "x", "a", again, sizeof(again)) && strcmp(path, again) == 0);
	CHECK(ready_path(FILE_NAME, "x", "a", again, sizeof(again)) && strcmp(again, FILE_NAME) == 0);
	CHECK(!ready_path("1", "/nonexistent/boot.kc", "a", again, sizeof(again)));
	snprintf(kc, sizeof(kc), "%s/ready-0.mem.1", dir);
	k = fopen(kc, "w");
	CHECK(k != NULL && fclose(k) == 0);
	struct timeval old[2] = {{time(NULL) - 3600, 0}, {time(NULL) - 3600, 0}};
	CHECK(utimes(kc, old) == 0);
	char keys[READY_KEEP + 2][16];
	for (int i = 0; i < READY_KEEP + 2; i++) {
		snprintf(keys[i], sizeof(keys[i]), "k%d", i);
		CHECK(ready_path("1", link, keys[i], path, sizeof(path)));
		ready_save(path, keys[i], a, &what);
		old[0].tv_sec = old[1].tv_sec = time(NULL) - 100 + i;
		CHECK(utimes(path, old) == 0);
	}
	CHECK(access(kc, F_OK) != 0);
	CHECK(ready_path("1", link, keys[1], path, sizeof(path)) && access(path, F_OK) != 0);
	CHECK(ready_path("1", link, keys[2], path, sizeof(path)) && ready_map(path, keys[2], b, RAM, &got));
	CHECK(ready_path("1", link, "k9", path, sizeof(path)));
	ready_save(path, "k9", a, &what);
	CHECK(ready_path("1", link, keys[2], path, sizeof(path)) && access(path, F_OK) == 0);
	CHECK(ready_path("1", link, keys[3], path, sizeof(path)) && access(path, F_OK) != 0);
	struct stat st;
	CHECK(ready_path("1", link, "k9", path, sizeof(path)) && stat(path, &st) == 0 && (st.st_mode & 0777) == 0644);
	puts("test_ready: ok");
	return 0;
}
