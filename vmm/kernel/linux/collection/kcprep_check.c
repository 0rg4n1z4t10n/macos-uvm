/*
 * Does kcprep.c leave a collection as XNU's own code would? Usage: kcprep_check KC
 * The other side is osfmk/mach/dyld_kernel_fixups.h from the public source; kcprep_check.sh builds this.
 */
#include <assert.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define KCNumKinds 3
#define MARK_AS_FIXUP_TEXT
#define dyldLogFunc(...) fprintf(stderr, __VA_ARGS__)
#include <mach-o/nlist.h>
#include "dyld_kernel_fixups.h"
#include <xhyve/firmware/kcprep.h>

#define BASE 0xffffff8000000000ull

static uint8_t *
place(const uint8_t *kc, size_t memory, int with_linkedit)
{
	uint8_t *mem = mmap(NULL, memory, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	assert(mem != MAP_FAILED);
	const struct mach_header_64 *mh = (const void *)kc;
	const struct load_command *lc = (const void *)(mh + 1);
	for (uint32_t i = 0; i < mh->ncmds; i++, lc = (const void *)((const uint8_t *)lc + lc->cmdsize)) {
		const struct segment_command_64 *s = (const void *)lc;
		if (lc->cmd != LC_SEGMENT_64 || s->vmsize == 0 || (!with_linkedit && strcmp(s->segname, "__LINKEDIT") == 0))
			continue;
		assert(s->vmaddr >= BASE && s->vmaddr - BASE + s->vmsize <= memory);
		memcpy(mem + (s->vmaddr - BASE), kc + s->fileoff, s->filesize);
	}
	return mem;
}

static int
empty_linkedit(uint8_t *mem, uint64_t header)
{
	const struct mach_header_64 *mh = (const void *)(mem + header);
	struct load_command *lc = (void *)(mem + header + sizeof(*mh));
	int found = 0;
	for (uint32_t i = 0; i < mh->ncmds; i++, lc = (void *)((uint8_t *)lc + lc->cmdsize)) {
		struct segment_command_64 *s = (void *)lc;
		if (lc->cmd == LC_FILESET_ENTRY)
			found += empty_linkedit(mem, ((const struct fileset_entry_command *)lc)->vmaddr - BASE);
		if (lc->cmd == LC_SEGMENT_64 && strcmp(s->segname, "__LINKEDIT") == 0) {
			s->vmsize = 0;
			found++;
		}
	}
	return found;
}

int
main(int argc, char **argv)
{
	struct stat st;
	int fd = argc == 2 ? open(argv[1], O_RDONLY) : -1;
	if (fd < 0 || fstat(fd, &st) != 0) {
		fprintf(stderr, "usage: kcprep_check KC\n");
		return 2;
	}
	const uint8_t *kc = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
	assert(kc != MAP_FAILED);

	uint64_t header = 0, base = ~0ull, link = 0, end = 0, commands = 0;
	const struct mach_header_64 *mh = (const void *)kc;
	const struct load_command *lc = (const void *)(mh + 1);
	for (uint32_t i = 0; i < mh->ncmds; i++, lc = (const void *)((const uint8_t *)lc + lc->cmdsize)) {
		const struct segment_command_64 *s = (const void *)lc;
		if (lc->cmd != LC_SEGMENT_64)
			continue;
		if (strcmp(s->segname, "__TEXT") == 0)
			header = s->vmaddr - BASE;
		if (strcmp(s->segname, "__LINKEDIT") == 0)
			link = s->vmaddr - BASE;
		base = s->vmaddr < base ? s->vmaddr : base;
		end = s->vmaddr - BASE + s->vmsize > end ? s->vmaddr - BASE + s->vmsize : end;
	}
	size_t memory = (end + 0x200000) & ~0x1fffffull;
	uint8_t *theirs = place(kc, memory, 1), *ours = place(kc, memory, 0), *before = place(kc, memory, 0);

	struct mach_header_64 *tmh = (void *)(theirs + header);
	const void *bases[KCNumKinds] = {(const void *)(uintptr_t)base};
	if (kernel_collection_slide(tmh, bases) != 0) {
		fprintf(stderr, "XNU's code refused the fixups\n");
		return 1;
	}

	const char *why = "";
	if (kc_drop_linkedit(ours, memory, kc, (size_t)st.st_size, header, &why) != 0) {
		fprintf(stderr, "kcprep refused: %s\n", why);
		return 1;
	}

	printf("%d headers with a __LINKEDIT\n", empty_linkedit(theirs, header));

	uint64_t changed = 0, differ = 0;
	for (uint64_t at = 0; at + 4 <= link; at += 4) {
		uint32_t a, b, c;
		memcpy(&a, theirs + at, 4), memcpy(&b, ours + at, 4), memcpy(&c, before + at, 4);
		changed += a != c;
		if (a == b)
			continue;
		if (b == 0 && (a == LC_SYMTAB || a == LC_DYLD_CHAINED_FIXUPS)) {
			commands++;
			continue;
		}
		if (differ++ < 10)
			fprintf(stderr, "differs at %#llx: %#x, ours %#x\n", (unsigned long long)at, a, b);
	}
	printf("%llu words changed by fixups, %llu load commands hidden, %llu other differences\n",
	    (unsigned long long)changed, (unsigned long long)commands, (unsigned long long)differ);
	return differ != 0;
}
