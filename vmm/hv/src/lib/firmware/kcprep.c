/*
 * A kernel collection without its __LINKEDIT segment.
 *
 * The kernel reads that segment twice right after its entry (vstart ->
 * i386_slide_and_rebase_image) and later frees it page by page, with an
 * interrupt to every other processor for each page
 * (OSKext::jettisonFileSetLinkeditSegment). With the collection at its link
 * address both reads can be done here instead:
 *
 *  - the kexts' chained fixups (kernel_collection_slide). They're applied to
 *    the loaded copy and their load command gets a number nobody looks for.
 *  - the slide of every symbol (kernel_collection_adjust_fileset_entry_addrs),
 *    which adds 0. The LC_SYMTAB commands are hidden the same way.
 *
 * The segment then gets the size 0, so there's nothing to free, also in the
 * headers of the kernel and the kexts: the kernel makes the range it finds
 * there read-only (OSKext::setVMAttributes), and it's ordinary memory now.
 * That's only right without the boot argument keepsyms=1.
 */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <xhyve/firmware/kcprep.h>

#define KERNEL_BASE 0xffffff8000000000ull
#define MAGIC 0xfeedfacfu
#define FILESET 12
#define SEGMENT_64 0x19
#define SYMTAB 2
#define CHAINED_FIXUPS 0x80000034u
#define FILESET_ENTRY 0x80000035u
#define HIDDEN 0
#define PAGE 4096
#define X86_64_KERNEL_CACHE 11
#define START_NONE 0xffff
#define START_MULTI 0x8000

struct image {
	uint8_t *mem;
	size_t size;
	const uint8_t *link;
	size_t link_size;
	uint64_t link_at;
	uint64_t header;
	uint64_t base;
	uint64_t fixups;
	uint32_t fixups_size;
	const char *why;
	uint8_t *unused;
	int (*gone)(void *, const char *, size_t);
	void *ctx;
	int left_out;
};

static int
fail(struct image *im, const char *why)
{
	im->why = why;
	return 1;
}

static int
inside(uint64_t at, uint64_t len, uint64_t size)
{
	return at <= size && len <= size - at;
}

#define GET(type, p) ({ type v_; memcpy(&v_, (p), sizeof(v_)); v_; })

static int
named(const uint8_t *segment, const char *name)
{
	return strncmp((const char *)segment + 8, name, 16) == 0;
}

/* Calls F for each load command of the Mach-O header at AT in guest memory. */
static int
each_command(struct image *im, uint64_t at, uint32_t filetype, int (*f)(struct image *, uint8_t *, uint32_t, uint32_t))
{
	if (!inside(at, 32, im->size) || GET(uint32_t, im->mem + at) != MAGIC)
		return fail(im, "no Mach-O header where one belongs");
	uint32_t count = GET(uint32_t, im->mem + at + 16), left = GET(uint32_t, im->mem + at + 20);
	if (filetype != 0 && GET(uint32_t, im->mem + at + 12) != filetype)
		return fail(im, "not a kernel collection");
	if (!inside(at + 32, left, im->size))
		return fail(im, "load commands outside guest memory");
	uint8_t *lc = im->mem + at + 32;
	while (count--) {
		if (left < 8)
			return fail(im, "load commands end early");
		uint32_t cmd = GET(uint32_t, lc), size = GET(uint32_t, lc + 4);
		if (size < 8 || size > left)
			return fail(im, "a load command has a wrong size");
		if ((cmd == SEGMENT_64 && size < 72) || (cmd == FILESET_ENTRY && size < 32) ||
		    ((cmd == CHAINED_FIXUPS || cmd == SYMTAB) && size < 16))
			return fail(im, "a load command is too short");
		if (f(im, lc, cmd, size) != 0)
			return 1;
		lc += size;
		left -= size;
	}
	return 0;
}

static int
nothing(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	(void)im, (void)lc, (void)cmd, (void)size;
	return 0;
}

static int
survey(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	(void)size;
	if (cmd == FILESET_ENTRY)
		return each_command(im, GET(uint64_t, lc + 8) - KERNEL_BASE, 0, nothing);
	if (cmd == CHAINED_FIXUPS) {
		im->fixups = GET(uint32_t, lc + 8);
		im->fixups_size = GET(uint32_t, lc + 12);
	}
	if (cmd != SEGMENT_64)
		return 0;
	uint64_t vmaddr = GET(uint64_t, lc + 24);
	if (named(lc, "__TEXT") && vmaddr != KERNEL_BASE + im->header)
		return fail(im, "the collection isn't at its link address");
	if (vmaddr < im->base)
		im->base = vmaddr;
	return 0;
}

static int
drop_inside(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	(void)im, (void)size;
	if (cmd == SYMTAB)
		memcpy(lc, &(uint32_t){HIDDEN}, 4);
	if (cmd == SEGMENT_64 && named(lc, "__LINKEDIT"))
		memset(lc + 32, 0, 8);
	return 0;
}

static int
drop(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	(void)size;
	if (cmd == FILESET_ENTRY)
		return each_command(im, GET(uint64_t, lc + 8) - KERNEL_BASE, 0, drop_inside);
	if (cmd == CHAINED_FIXUPS)
		memcpy(lc, &(uint32_t){HIDDEN}, 4);
	if (cmd == SEGMENT_64 && named(lc, "__LINKEDIT"))
		memset(lc + 32, 0, 8);
	return 0;
}

enum pass { CHECK, APPLY, SKIP };

/* One page's chain, as walk_chain and fixup_value in XNU's dyld_kernel_fixups.h. */
static int
chain(struct image *im, uint64_t page, uint32_t offset, uint32_t page_size, enum pass pass)
{
	for (;;) {
		uint64_t at = page + offset;
		if (offset >= page_size || !inside(at, 8, im->size))
			return fail(im, "a chained fixup leaves its page");
		uint64_t v = GET(uint64_t, im->mem + at);
		uint32_t next = (v >> 51) & 0xfff;
		if (v >> 63 || ((v >> 30) & 3) != 0)
			return fail(im, "a chained fixup of an unknown kind");
		if (pass == APPLY) {
			uint64_t to = im->base + (v & 0x3fffffff);
			memcpy(im->mem + at, &to, 8);
		}
		if (next == 0)
			return 0;
		offset += next;
	}
}

static int
fixups(struct image *im, enum pass pass)
{
	if (im->fixups == 0)
		return 0;
	uint64_t at = im->fixups - im->link_at, end = at + im->fixups_size;
	if (im->fixups < im->link_at || !inside(at, im->fixups_size, im->link_size) || im->fixups_size < 28)
		return fail(im, "the chained fixups lie outside __LINKEDIT");
	uint64_t starts = at + GET(uint32_t, im->link + at + 4);
	if (!inside(starts, 4, end))
		return fail(im, "the chained fixups end early");
	uint32_t segments = GET(uint32_t, im->link + starts);
	if (!inside(starts + 4, 4ull * segments, end))
		return fail(im, "the chained fixups end early");
	for (uint32_t s = 0; s < segments; s++) {
		uint32_t offset = GET(uint32_t, im->link + starts + 4 + 4ull * s);
		if (offset == 0)
			continue;
		uint64_t info = starts + offset;
		if (!inside(info, 24, end))
			return fail(im, "the chained fixups end early");
		uint32_t page_size = GET(uint16_t, im->link + info + 4), pages = GET(uint16_t, im->link + info + 20);
		uint64_t segment = GET(uint64_t, im->link + info + 8);
		if (GET(uint16_t, im->link + info + 6) != X86_64_KERNEL_CACHE)
			return fail(im, "chained fixups of an unknown format");
		if (!inside(info + 22, 2ull * pages, end))
			return fail(im, "the chained fixups end early");
		for (uint32_t p = 0; p < pages; p++) {
			uint32_t start = GET(uint16_t, im->link + info + 22 + 2ull * p);
			if (start == START_NONE)
				continue;
			if (start & START_MULTI)
				return fail(im, "a page with several chains of fixups");
			uint64_t page = im->header + segment + (uint64_t)p * page_size;
			if (pass != SKIP && chain(im, page, start, page_size, pass) != 0)
				return 1;
			if (pass == SKIP && page_size == PAGE && page < im->size && im->unused[page / PAGE])
				memcpy((uint8_t *)(uintptr_t)im->link + info + 22 + 2ull * p, &(uint16_t){START_NONE}, 2);
		}
	}
	return 0;
}

int
kc_drop_linkedit(uint8_t *guest, size_t guest_size, const uint8_t *kc, size_t kc_size, uint64_t header, const char **why)
{
	struct image im = {.mem = guest, .size = guest_size, .header = header, .base = ~0ull};
	int failed = each_command(&im, header, FILESET, survey);

	if (!failed) {
		const uint8_t *lc = guest + header + 32;
		for (uint32_t n = GET(uint32_t, guest + header + 16); n--; lc += GET(uint32_t, lc + 4)) {
			if (GET(uint32_t, lc) != SEGMENT_64 || !named(lc, "__LINKEDIT"))
				continue;
			im.link_at = GET(uint64_t, lc + 40);
			im.link_size = GET(uint64_t, lc + 48);
			if (inside(im.link_at, im.link_size, kc_size))
				im.link = kc + im.link_at;
		}
		failed = im.link == NULL ? fail(&im, "no __LINKEDIT in the file") : fixups(&im, CHECK);
	}
	if (failed) {
		*why = im.why;
		return 1;
	}
	fixups(&im, APPLY);
	return each_command(&im, header, FILESET, drop);
}

static int
leaves(struct image *im, const uint8_t *lc, uint32_t size)
{
	uint32_t name = GET(uint32_t, lc + 24);
	return name < size && im->gone(im->ctx, (const char *)lc + name, strnlen((const char *)lc + name, size - name));
}

static int
mark(struct image *im, uint8_t *lc, uint32_t cmd, uint8_t value)
{
	if (cmd != SEGMENT_64 || named(lc, "__LINKEDIT"))
		return 0;
	uint64_t at = GET(uint64_t, lc + 24) - KERNEL_BASE, size = GET(uint64_t, lc + 32);
	if (!inside(at, size, im->size))
		return fail(im, "a kext's segment lies outside guest memory");
	if (size != 0)
		memset(im->unused + at / PAGE, value, (at + size - 1) / PAGE - at / PAGE + 1);
	return 0;
}

static int
mark_gone(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	(void)size;
	return mark(im, lc, cmd, 1);
}

static int
mark_kept(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	(void)size;
	return mark(im, lc, cmd, 0);
}

static int
count_gone(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	if (cmd != FILESET_ENTRY || !leaves(im, lc, size))
		return 0;
	im->left_out++;
	return each_command(im, GET(uint64_t, lc + 8) - KERNEL_BASE, 0, mark_gone);
}

static int
keep_rest(struct image *im, uint8_t *lc, uint32_t cmd, uint32_t size)
{
	if (cmd != FILESET_ENTRY || leaves(im, lc, size))
		return 0;
	return each_command(im, GET(uint64_t, lc + 8) - KERNEL_BASE, 0, mark_kept);
}

int
kc_leave_out(uint8_t *guest, size_t guest_size, uint64_t header, uint64_t link, uint64_t link_at, uint64_t link_size,
    int (*gone)(void *ctx, const char *bundle, size_t len), void *ctx, const char **why)
{
	struct image im = {.mem = guest, .size = guest_size, .header = header, .base = ~0ull, .link = guest + link, .link_at = link_at,
	    .link_size = link_size, .gone = gone, .ctx = ctx, .unused = calloc(guest_size / PAGE + 1, 1)};
	int failed = im.unused == NULL || !inside(link, link_size, guest_size) ? fail(&im, "no room") : each_command(&im, header, FILESET, survey) ||
	    each_command(&im, header, FILESET, count_gone) || each_command(&im, header, FILESET, keep_rest) || fixups(&im, CHECK);

	if (failed) {
		free(im.unused);
		*why = im.why;
		return -1;
	}
	fixups(&im, SKIP);
	free(im.unused);
	uint32_t count = GET(uint32_t, guest + header + 16), bytes = GET(uint32_t, guest + header + 20), kept = 0;
	uint8_t *from = guest + header + 32, *to = from, *end = from + bytes;
	for (uint32_t i = 0; i < count; i++) {
		uint32_t size = GET(uint32_t, from + 4);
		if (GET(uint32_t, from) != FILESET_ENTRY || !leaves(&im, from, size)) {
			memmove(to, from, size);
			to += size;
			kept++;
		}
		from += size;
	}
	memset(to, 0, (size_t)(end - to));
	memcpy(guest + header + 16, &kept, 4);
	memcpy(guest + header + 20, &(uint32_t){(uint32_t)(to - guest - header - 32)}, 4);
	return im.left_out;
}
