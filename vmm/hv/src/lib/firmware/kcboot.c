/*
 * Direct boot of an x86_64 macOS kernel collection, without firmware or boot
 * loader: what boot.efi would do, reduced to what a VM needs.
 *
 *   -f kcboot,KC,BOOT_UUID[,BOOT_ARGS]
 *
 * KC is a BootKernelExtensions.kc (MH_FILESET), placed at its link address,
 * so the kernel's own relocations have nothing to do; the kernel applies the
 * kexts' chained fixups itself from KC_hdrs_vaddr (i386_slide_and_rebase_image).
 * BOOT_UUID is the APFS volume group UUID boot.efi passes as boot-uuid (the
 * name of the collection's folder in the Preboot volume). The kernel is entered at _pstart in 32-bit protected
 * mode with paging off and boot_args in %eax, as osfmk/x86_64/start.s expects.
 * Its device tree, EFI memory map and EFI system table follow what boot.efi
 * hands over (vmm/tools/kentry.py shows a captured one); EFI runtime services
 * are stubs: an empty NVRAM, EFI_UNSUPPORTED for the rest. ACPI and SMBIOS tables are uvm-vmm's
 * own (acpitbl.c, smbiostbl.c).
 */

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <fcntl.h>
#include <pthread.h>
#include <unistd.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/firmware/kcboot.h>
#include <xhyve/marks.h>

#define KERNEL_BASE 0xffffff8000000000ull
#define PAGE 0x1000ull
#define ACPI_RSDP 0xf2400ull
#define SMBIOS_EP 0xf1000ull
#define LC_SEGMENT_64 0x19
#define LC_SYMTAB 0x2
#define LC_UNIXTHREAD 0x5
#define LC_FILESET_ENTRY 0x80000035
#define LC_DYLD_CHAINED_FIXUPS 0x80000034
#define DYLD_CHAINED_PTR_X86_64_KERNEL_CACHE 11
#define DYLD_CHAINED_PTR_START_NONE 0xffff
#define FSB_FREQUENCY 134217000ull

static struct {
	char *kc;
	char *uuid;
	char *cmdline;
} config;

struct efi_memory_range {
	uint32_t type, pad;
	uint64_t phys, virt, pages, attr;
};

struct boot_args {
	uint16_t Revision, Version;
	uint8_t efiMode, debugMode;
	uint16_t flags;
	char CommandLine[1024];
	uint32_t MemoryMap, MemoryMapSize, MemoryMapDescriptorSize, MemoryMapDescriptorVersion;
	uint32_t VideoV1[6];
	uint32_t deviceTreeP, deviceTreeLength;
	uint32_t kaddr, ksize;
	uint32_t efiRuntimeServicesPageStart, efiRuntimeServicesPageCount;
	uint64_t efiRuntimeServicesVirtualPageStart;
	uint32_t efiSystemTable, kslide;
	uint32_t performanceDataStart, performanceDataSize;
	uint32_t keyStoreDataStart, keyStoreDataSize;
	uint64_t bootMemStart, bootMemSize, PhysicalMemorySize, FSBFrequency, pciConfigSpaceBaseAddress;
	uint32_t pciConfigSpaceStartBusNumber, pciConfigSpaceEndBusNumber;
	uint32_t csrActiveConfig, csrCapabilities, boot_SMC_plimit;
	uint16_t bootProgressMeterStart, bootProgressMeterEnd;
	struct {
		uint32_t v_display, v_rowBytes, v_width, v_height, v_depth;
		uint8_t v_rotate, v_resv_byte[3];
		uint32_t v_resv[6];
		uint64_t v_baseAddr;
	} Video;
	uint32_t apfsDataStart, apfsDataSize;
	uint64_t KC_hdrs_vaddr;
	uint64_t arv[8];
	uint32_t reserved[692];
};

_Static_assert(__builtin_offsetof(struct boot_args, kslide) == 1108, "boot_args layout");
_Static_assert(__builtin_offsetof(struct boot_args, KC_hdrs_vaddr) == 1256, "boot_args layout");

static uint8_t *guest;
static size_t lowmem;

static void *
gpa(uint64_t addr)
{
	return guest + addr;
}

static uint32_t
crc32(const void *buf, size_t len)
{
	const uint8_t *p = buf;
	uint32_t c = 0xffffffffu;
	while (len--) {
		c ^= *p++;
		for (int k = 0; k < 8; k++)
			c = (c >> 1) ^ (0xedb88320u & (0u - (c & 1)));
	}
	return ~c;
}

/* The flattened device tree XNU reads (pexpert/gen/device_tree.c). */
struct dt {
	uint8_t *buf;
	size_t len, cap;
};

static size_t
dt_node(struct dt *t)
{
	size_t at = t->len;
	memset(t->buf + at, 0, 8);
	t->len += 8;
	return at;
}

static void
dt_prop(struct dt *t, size_t node, const char *name, const void *val, uint32_t len)
{
	uint8_t *p = t->buf + t->len;
	memset(p, 0, 36);
	strncpy((char *)p, name, 31);
	memcpy(p + 32, &len, 4);
	memcpy(p + 36, val, len);
	memset(p + 36 + len, 0, ((len + 3) & ~3u) - len);
	t->len += 36 + ((len + 3) & ~3u);
	(*(uint32_t *)(t->buf + node))++;
}

static void
dt_str(struct dt *t, size_t node, const char *name, const char *s)
{
	dt_prop(t, node, name, s, (uint32_t)strlen(s) + 1);
}

static void
dt_u32(struct dt *t, size_t node, const char *name, uint32_t v)
{
	dt_prop(t, node, name, &v, 4);
}

static void
dt_u64(struct dt *t, size_t node, const char *name, uint64_t v)
{
	dt_prop(t, node, name, &v, 8);
}

static void
dt_utf16(struct dt *t, size_t node, const char *name, const char *s)
{
	uint16_t w[64];
	size_t n = strlen(s);
	for (size_t i = 0; i <= n && i < 63; i++)
		w[i] = (uint8_t)s[i];
	dt_prop(t, node, name, w, (uint32_t)(2 * (n + 1)));
}

static size_t
dt_child(struct dt *t, size_t parent, const char *name)
{
	(*(uint32_t *)(t->buf + parent + 4))++;
	size_t n = dt_node(t);
	dt_str(t, n, "name", name);
	return n;
}

static void
guid(uint8_t out[16], uint32_t d1, uint16_t d2, uint16_t d3, uint64_t d4)
{
	memcpy(out, &d1, 4);
	memcpy(out + 4, &d2, 2);
	memcpy(out + 6, &d3, 2);
	for (int i = 0; i < 8; i++)
		out[8 + i] = (uint8_t)(d4 >> (56 - 8 * i));
}

static void
dt_config_table(struct dt *t, size_t parent, const char *name, const uint8_t g[16], uint64_t table, const char *alias)
{
	size_t n = dt_child(t, parent, name);
	dt_prop(t, n, "guid", g, 16);
	dt_u64(t, n, "table", table);
	if (alias)
		dt_str(t, n, "alias", alias);
}

int
kcboot_init(char *kc, char *uuid, char *cmdline)
{
	if (kc == NULL || uuid == NULL)
		return 1;
	config.kc = kc;
	config.uuid = uuid;
	config.cmdline = cmdline ? cmdline : "";
	return 0;
}

static uint64_t
load_file(const char *path, uint64_t to)
{
	struct stat st;
	int fd = open(path, O_RDONLY);

	if (fd < 0 || fstat(fd, &st) < 0 || to + (uint64_t)st.st_size + PAGE > lowmem ||
	    read(fd, gpa(to), (size_t)st.st_size) != st.st_size) {
		perror(path);
		exit(1);
	}
	close(fd);
	return (uint64_t)st.st_size;
}

/* The entry point in the commands at MH: a collection made by kmutil doesn't start with _pstart as Apple's does. */
static uint64_t
entry_point(const uint8_t *kc, const uint8_t *mh)
{
	const uint8_t *lc = mh + 32;
	uint64_t rip;
	for (uint32_t i = 0; i < ((const uint32_t *)mh)[4]; i++, lc += ((const uint32_t *)lc)[1]) {
		uint32_t cmd = ((const uint32_t *)lc)[0];
		if (cmd == LC_UNIXTHREAD && (rip = *(const uint64_t *)(lc + 16 + 16 * 8)) != 0)
			return rip >= KERNEL_BASE ? rip - KERNEL_BASE : rip;
		if (cmd == LC_FILESET_ENTRY && mh == kc &&
		    strcmp((const char *)lc + *(const uint32_t *)(lc + 24), "com.apple.kernel") == 0 &&
		    (rip = entry_point(kc, kc + *(const uint64_t *)(lc + 16))) != 0)
			return rip;
	}
	return 0;
}

/* The kernel's own Mach-O header inside the collection KC. */
static const uint8_t *
kernel_header(const uint8_t *kc)
{
	const uint8_t *lc = kc + 32;
	for (uint32_t i = 0; i < ((const uint32_t *)kc)[4]; i++, lc += ((const uint32_t *)lc)[1])
		if (((const uint32_t *)lc)[0] == LC_FILESET_ENTRY &&
		    strcmp((const char *)lc + *(const uint32_t *)(lc + 24), "com.apple.kernel") == 0)
			return kc + *(const uint64_t *)(lc + 16);
	return NULL;
}

/* The address range from symbol NAME to the next symbol; false unless NAME is there once. */
static bool
symbol_range(const uint8_t *kc, size_t kc_size, const char *name, uint64_t *start, uint64_t *end)
{
	struct nlist { uint32_t strx; uint8_t type, sect; uint16_t desc; uint64_t value; };
	const uint8_t *mh = kernel_header(kc), *lc;
	const uint32_t *symtab = NULL;
	int found = 0;

	if (mh == NULL)
		return false;
	lc = mh + 32;
	for (uint32_t i = 0; i < ((const uint32_t *)mh)[4]; i++, lc += ((const uint32_t *)lc)[1])
		if (((const uint32_t *)lc)[0] == LC_SYMTAB)
			symtab = (const uint32_t *)lc;
	if (symtab == NULL || symtab[2] + (uint64_t)symtab[3] * sizeof(struct nlist) > kc_size ||
	    (uint64_t)symtab[4] + symtab[5] > kc_size || symtab[5] == 0 || kc[symtab[4] + symtab[5] - 1] != 0)
		return false;
	const struct nlist *sym = (const struct nlist *)(kc + symtab[2]);
	const char *strings = (const char *)kc + symtab[4];
	for (uint32_t i = 0; i < symtab[3]; i++)
		if ((sym[i].type & 0xee) == 0xe && sym[i].strx < symtab[5] && strcmp(strings + sym[i].strx, name) == 0) {
			*start = sym[i].value;
			found++;
		}
	*end = ~0ull;
	for (uint32_t i = 0; i < symtab[3]; i++)
		if ((sym[i].type & 0xee) == 0xe && sym[i].value > *start && sym[i].value < *end)
			*end = sym[i].value;
	return found == 1 && *end != ~0ull;
}

/*
 * pmap_init() zeroes its tables, about 1% of memory, by asking for them with
 * KMA_NOFAIL | KMA_ZERO | KMA_KOBJECT | KMA_PERMANENT (movl $0x200181, %ecx, then a call). Here they are zero already, so KMA_ZERO goes.
 * Only the loaded copy changes, and only if the place is there exactly once.
 */
static void
skip_zeroing(const uint8_t *kc, size_t kc_size)
{
	static const uint8_t code[] = {0xb9, 0x81, 0x01, 0x20, 0x00};
	uint64_t start, end;
	uint8_t *place = NULL;
	int found = 0;

	if (!symbol_range(kc, kc_size, "_pmap_init", &start, &end) || start < KERNEL_BASE ||
	    end - KERNEL_BASE > lowmem || end - start > 0x10000) {
		fprintf(stderr, "kcboot: no pmap_init symbol, kernel left as it is\n");
		return;
	}
	uint8_t *p = gpa(start - KERNEL_BASE);
	for (uint64_t i = 0; i + sizeof(code) + 8 <= end - start; i++)
		if (memcmp(p + i, code, sizeof(code)) == 0 && memchr(p + i + sizeof(code), 0xe8, 8) != NULL) {
			place = p + i;
			found++;
		}
	if (found == 1)
		place[1] = 0x01;
	fprintf(stderr, "kcboot: pmap_init's zeroing found %d times, %s\n", found, found == 1 ? "taken out" : "kernel left as it is");
}

/* The one call in the code from START to END that goes to TARGET. */
static uint8_t *
call_to(uint64_t start, uint64_t end, uint64_t target)
{
	uint8_t *place = NULL, *p = gpa(start - KERNEL_BASE);
	int32_t offset;
	int found = 0;

	for (uint64_t i = 0; i + 5 <= end - start; i++) {
		memcpy(&offset, p + i + 1, 4);
		if (p[i] == 0xe8 && start + i + 5 + (uint64_t)(int64_t)offset == target) {
			place = p + i;
			found++;
		}
	}
	return found == 1 ? place : NULL;
}

/* The end of the code in the kernel's segment that holds INSIDE, if SIZE more bytes fit into its last page; START is its beginning. */
static uint64_t
text_end(const uint8_t *kc, uint64_t inside, size_t size, uint64_t *start)
{
	const uint8_t *mh = kernel_header(kc), *lc = mh + 32;

	for (uint32_t i = 0; mh != NULL && i < ((const uint32_t *)mh)[4]; i++, lc += ((const uint32_t *)lc)[1]) {
		uint64_t vmaddr = *(const uint64_t *)(lc + 24), vmsize = *(const uint64_t *)(lc + 32), end = 0;
		if (((const uint32_t *)lc)[0] != LC_SEGMENT_64 || inside < vmaddr || inside >= vmaddr + vmsize)
			continue;
		for (uint32_t n = 0; n < ((const uint32_t *)lc)[16]; n++) {
			const uint8_t *section = lc + 72 + 80 * n;
			uint64_t section_end = *(const uint64_t *)(section + 32) + *(const uint64_t *)(section + 40);
			if (section_end > end)
				end = section_end;
		}
		end = (end + 15) & ~15ull;
		*start = vmaddr;
		if (end <= inside || end + size > vmaddr + vmsize || end + size - KERNEL_BASE > lowmem)
			return 0;
		for (size_t n = 0; n < size; n++) {
			uint8_t byte = *(uint8_t *)gpa(end - KERNEL_BASE + n);
			if (byte != 0 && byte != 0xcc && byte != 0x90)
				return 0;
		}
		return end;
	}
	return 0;
}

/*
 * With delay_above_gb the kernel sets up the remaining page structs right after it starts process 1, and the two
 * compete. vm_page_grab() takes pages that aren't set up yet when it runs low, so that work can wait: the call in
 * kernel_bootstrap_thread() first sleeps MS milliseconds. The few instructions for that go to the unused end of the
 * last page of the kernel's text.
 */
static void
free_pages_later(const uint8_t *kc, size_t kc_size, uint32_t ms)
{
	/* push %rbp; mov %rsp, %rbp; mov $ms, %edi; call _IOSleep; pop %rbp; jmp _vm_free_delayed_pages */
	uint8_t code[] = {0x55, 0x48, 0x89, 0xe5, 0xbf, 0, 0, 0, 0, 0xe8, 0, 0, 0, 0, 0x5d, 0xe9, 0, 0, 0, 0}, *call;
	static const char *const names[] = {"_vm_free_delayed_pages", "_IOSleep"};
	uint64_t at[2], end[2], text = 0, room;
	int32_t to_room, to_sleep, to_pages;

	for (int i = 0; i < 2; i++)
		if (!symbol_range(kc, kc_size, names[i], &at[i], &end[i]) || at[i] < KERNEL_BASE || end[i] - KERNEL_BASE > lowmem) {
			fprintf(stderr, "kcboot: no symbol %s, pages are freed as usual\n", names[i]);
			return;
		}
	if ((room = text_end(kc, at[0], sizeof(code), &text)) == 0 || (call = call_to(text, room, at[0])) == NULL) {
		fprintf(stderr, "kcboot: %s, pages are freed as usual\n", room == 0 ? "no room" : "no single call");
		return;
	}
	to_room = (int32_t)(room - (text + (uint64_t)(call - (uint8_t *)gpa(text - KERNEL_BASE)) + 5));
	to_sleep = (int32_t)(at[1] - (room + 14));
	to_pages = (int32_t)(at[0] - (room + sizeof(code)));
	memcpy(code + 5, &ms, 4);
	memcpy(code + 10, &to_sleep, 4);
	memcpy(code + 16, &to_pages, 4);
	memcpy(gpa(room - KERNEL_BASE), code, sizeof(code));
	memcpy(call + 1, &to_room, 4);
	fprintf(stderr, "kcboot: the remaining pages are freed %u ms later\n", ms);
}

/*
 * With delay_above_gb, vm_free_delayed_pages_contig() sets up 1 GB of page structs at each request for contiguous
 * memory as long as less than 1 GB is free (VM_DELAY_PAGE_CHUNK), so the first disk driver waits for most of the
 * work that was put off. Here the chunk becomes 16 MB. The place is static, so the comparison with
 * vm_page_free_count tells it apart.
 */
static void
small_page_chunks(const uint8_t *kc, size_t kc_size)
{
	const uint32_t chunk = 0x40000, small = 0x1000;
	uint64_t count, count_end, inside, inside_end, text = 0, end;
	uint8_t *places[2], *p;
	int found = 0;

	if (!symbol_range(kc, kc_size, "_vm_page_free_count", &count, &count_end) ||
	    !symbol_range(kc, kc_size, "_vm_free_delayed_pages", &inside, &inside_end) ||
	    (end = text_end(kc, inside, 0, &text)) == 0 || text < KERNEL_BASE) {
		fprintf(stderr, "kcboot: page chunks as usual, no symbols\n");
		return;
	}
	p = gpa(text - KERNEL_BASE);
	for (uint64_t i = 64; i + 68 <= end - text; i++) {
		uint32_t value;
		int32_t offset;
		bool near = false;
		memcpy(&value, p + i, 4);
		if (value != chunk && value != chunk - 1)
			continue;
		for (uint64_t j = i - 64; j < i + 64 && !near; j++) {
			memcpy(&offset, p + j, 4);
			uint64_t to = text + j + 4 + (uint64_t)(int64_t)offset;
			near = to == count || to + 4 == count;
		}
		if (near && found++ < 2)
			places[found - 1] = p + i;
	}
	bool one = found == 1 || (found == 2 && places[1] - places[0] < 128);
	for (int i = 0; one && i < found; i++) {
		uint32_t value;
		memcpy(&value, places[i], 4);
		value -= chunk - small;
		memcpy(places[i], &value, 4);
	}
	fprintf(stderr, "kcboot: page chunk found %d times, %s\n", found, one ? "now 16 MB" : "left as it is");
}

/* One pass over the kexts' chained pointers; it changes them only if APPLY. -1 if something is unusual. */
static int64_t
fixup_pass(uint64_t starts, uint64_t limit, uint64_t text, uint64_t base, bool apply)
{
	uint32_t segments = *(const uint32_t *)gpa(starts);
	int64_t pointers = 0;

	if (segments > 4096 || starts + 4 + 4ull * segments > limit)
		return -1;
	for (uint32_t s = 0; s < segments; s++) {
		uint64_t at = ((const uint32_t *)gpa(starts))[1 + s];
		if (at == 0)
			continue;
		at += starts;
		if (at + 22 > limit)
			return -1;
		uint16_t page_size, format, pages, first;
		uint64_t offset;
		memcpy(&page_size, gpa(at + 4), 2);
		memcpy(&format, gpa(at + 6), 2);
		memcpy(&offset, gpa(at + 8), 8);
		memcpy(&pages, gpa(at + 20), 2);
		if (format != DYLD_CHAINED_PTR_X86_64_KERNEL_CACHE || at + 22 + 2ull * pages > limit)
			return -1;
		for (uint32_t p = 0; p < pages; p++) {
			memcpy(&first, gpa(at + 22 + 2 * p), 2);
			if (first == DYLD_CHAINED_PTR_START_NONE)
				continue;
			uint64_t to = text + offset + (uint64_t)p * page_size + first, raw, next;
			do {
				if ((first & 0x8000) != 0 || to + 8 > lowmem)
					return -1;
				memcpy(&raw, gpa(to), 8);
				next = raw >> 51 & 0xfff;
				if ((raw >> 30 & 3) != 0 || raw >> 63 != 0)
					return -1;
				raw = base + (raw & 0x3fffffff);
				if (apply)
					memcpy(gpa(to), &raw, 8);
				to += next;
				pointers++;
			} while (next != 0);
		}
	}
	return pointers;
}

/*
 * The kernel's first act is to walk the chained pointers of all kexts and to add its slide, 0 here, to every symbol, which touches
 * most of the collection. Done here, the kernel finds an empty list, and the pages of kexts that never load stay untouched.
 * TEXT is where the collection's header is, LO its lowest segment, as PE_set_kc_header() finds it.
 */
static void
fix_up(const uint8_t *kc, size_t kc_size, uint64_t text, uint64_t lo)
{
	const uint8_t *lc = kc + 32;
	uint64_t linkedit = 0, linkedit_off = 0, linkedit_size = 0, starts, start, end;
	uint32_t fixups = 0, fixups_size = 0;
	int64_t pointers;

	for (uint32_t i = 0; i < ((const uint32_t *)kc)[4]; i++, lc += ((const uint32_t *)lc)[1]) {
		uint32_t cmd = ((const uint32_t *)lc)[0];
		if (cmd == LC_DYLD_CHAINED_FIXUPS) {
			fixups = ((const uint32_t *)lc)[2];
			fixups_size = ((const uint32_t *)lc)[3];
		} else if (cmd == LC_SEGMENT_64 && strncmp((const char *)lc + 8, "__LINKEDIT", 16) == 0) {
			linkedit = *(const uint64_t *)(lc + 24) - KERNEL_BASE;
			linkedit_off = *(const uint64_t *)(lc + 40);
			linkedit_size = *(const uint64_t *)(lc + 48);
		}
	}
	if (linkedit == 0 || fixups < linkedit_off || (uint64_t)fixups + fixups_size > linkedit_off + linkedit_size || fixups_size < 32) {
		fprintf(stderr, "kcboot: no chained pointers, the kernel does its own\n");
		return;
	}
	fixups += (uint32_t)(linkedit - linkedit_off);
	starts = fixups + ((const uint32_t *)gpa(fixups))[1];
	if (starts + 4 > (uint64_t)fixups + fixups_size ||
	    fixup_pass(starts, (uint64_t)fixups + fixups_size, text - KERNEL_BASE, lo, false) < 0) {
		fprintf(stderr, "kcboot: chained pointers of another kind, the kernel does its own\n");
		return;
	}
	pointers = fixup_pass(starts, (uint64_t)fixups + fixups_size, text - KERNEL_BASE, lo, true);
	*(uint32_t *)gpa(starts) = 0;
	bool symbols = symbol_range(kc, kc_size, "_kernel_collection_adjust_fileset_entry_addrs", &start, &end) && start >= KERNEL_BASE &&
	    end - KERNEL_BASE <= lowmem;
	if (symbols)
		*(uint8_t *)gpa(start - KERNEL_BASE) = 0xc3;
	fprintf(stderr, "kcboot: %lld chained pointers done, symbols %s\n", (long long)pointers, symbols ? "left alone" : "still walked");
}

/*
 * UVM_VMM_WATCH=NAME[,NAME...]: says when these variables of the kernel change, without slowing the guest down: a
 * thread looks at them every 0.5 ms for a minute. Seconds since UVM_T0 (an epoch), or since now.
 */
static struct { char name[64]; volatile uint32_t *at; uint32_t was; } watched[24];
static int watching;

static double
seconds(void)
{
	struct timeval now;
	gettimeofday(&now, NULL);
	return (double)now.tv_sec + now.tv_usec / 1e6;
}

static void *
watch_thread(void *arg)
{
	double t0 = getenv("UVM_T0") != NULL ? atof(getenv("UVM_T0")) : seconds();
	(void)arg;
	while (seconds() < t0 + 60) {
		for (int i = 0; i < watching; i++) {
			uint32_t v = *watched[i].at;
			if (v != watched[i].was)
				fprintf(stderr, "watch %8.3f %s %#x\n", seconds() - t0, watched[i].name, v);
			watched[i].was = v;
		}
		usleep(500);
	}
	return NULL;
}

static void
watch(const uint8_t *kc, size_t kc_size, const char *names)
{
	char symbol[66];
	uint64_t start, end;
	pthread_t thread;

	while (*names && watching < 24) {
		int n = (int)strcspn(names, ",");
		snprintf(symbol, sizeof(symbol), "_%.*s", n, names);
		if (symbol_range(kc, kc_size, symbol, &start, &end) && start >= KERNEL_BASE && start - KERNEL_BASE + 4 <= lowmem) {
			snprintf(watched[watching].name, sizeof(watched[0].name), "%.*s", n, names);
			watched[watching].at = gpa(start - KERNEL_BASE);
			watched[watching].was = *watched[watching].at;
			watching++;
		} else
			fprintf(stderr, "watch: no symbol %s\n", symbol);
		names += n + (names[n] == ',');
	}
	if (watching && pthread_create(&thread, NULL, watch_thread, NULL) == 0)
		pthread_detach(thread);
}

uint64_t
kcboot(void)
{
	struct stat st;
	const uint8_t *kc;
	uint64_t lo = ~0ull, hi = 0, mh_vm = 0;
	int fd;

	lowmem = xh_vm_get_lowmem_size();
	guest = xh_vm_map_gpa(0, lowmem);
	if ((fd = open(config.kc, O_RDONLY)) < 0 || fstat(fd, &st) < 0 ||
	    (kc = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0)) == MAP_FAILED) {
		perror(config.kc);
		exit(1);
	}

	const uint32_t *mh = (const uint32_t *)kc;
	if (mh[0] != 0xfeedfacf || mh[3] != 12) {
		fprintf(stderr, "kcboot: %s is not a kernel collection\n", config.kc);
		exit(1);
	}
	const uint8_t *lc = kc + 32;
	for (uint32_t i = 0; i < mh[4]; i++) {
		uint32_t cmd = ((const uint32_t *)lc)[0], size = ((const uint32_t *)lc)[1];
		if (cmd == LC_SEGMENT_64) {
			uint64_t vmaddr = *(const uint64_t *)(lc + 24), vmsize = *(const uint64_t *)(lc + 32);
			uint64_t fileoff = *(const uint64_t *)(lc + 40), filesize = *(const uint64_t *)(lc + 48);
			if (vmsize) {
				if (vmaddr < KERNEL_BASE || vmaddr + vmsize - KERNEL_BASE > lowmem) {
					fprintf(stderr, "kcboot: segment at %#llx outside guest memory\n", (unsigned long long)vmaddr);
					exit(1);
				}
				/* The rest of the segment stays as it is: the VM's memory is new, so it's zero. */
				if (pread(fd, gpa(vmaddr - KERNEL_BASE), filesize, (off_t)fileoff) != (ssize_t)filesize) {
					fprintf(stderr, "kcboot: %s ends early\n", config.kc);
					exit(1);
				}
				if (vmaddr < lo)
					lo = vmaddr;
				if (vmaddr + vmsize > hi)
					hi = vmaddr + vmsize;
			}
			if (strncmp((const char *)lc + 8, "__TEXT", 16) == 0)
				mh_vm = vmaddr;
		}
		lc += size;
	}
	uvm_mark("kernel collection copied");
	/* Guest memory is newly mapped for each start, and nothing below writes to a type 7 range of the memory map. */
	const char *fresh = getenv("UVM_VMM_FRESH_MEMORY");
	if (fresh != NULL && *fresh == '1')
		skip_zeroing(kc, (size_t)st.st_size);
	if (getenv("UVM_VMM_PAGES_LATER") != NULL && atoi(getenv("UVM_VMM_PAGES_LATER")) > 0)
		free_pages_later(kc, (size_t)st.st_size, (uint32_t)atoi(getenv("UVM_VMM_PAGES_LATER")));

	if (getenv("UVM_VMM_PAGE_CHUNK") != NULL && *getenv("UVM_VMM_PAGE_CHUNK") == '1')
		small_page_chunks(kc, (size_t)st.st_size);

	const char *fixups = getenv("UVM_VMM_FIXUPS");
	if (fixups != NULL && *fixups == '1' && mh_vm != 0)
		fix_up(kc, (size_t)st.st_size, mh_vm, lo);

	if (getenv("UVM_VMM_WATCH") != NULL)
		watch(kc, (size_t)st.st_size, getenv("UVM_VMM_WATCH"));

	uint64_t kaddr = lo - KERNEL_BASE, entry = entry_point(kc, kc);
	if (entry < kaddr || entry >= hi - KERNEL_BASE)
		entry = kaddr;
	uint64_t area = (hi - KERNEL_BASE + PAGE - 1) & ~(PAGE - 1);
	/* UVM_VMM_RAMDISK=FILE: a disk in memory; rd=md0 makes it the root. */
	uint64_t disk[2] = {area, 0};
	if (getenv("UVM_VMM_RAMDISK") != NULL) {
		disk[1] = load_file(getenv("UVM_VMM_RAMDISK"), area);
		area += (disk[1] + PAGE - 1) & ~(PAGE - 1);
		disk[1] = area - disk[0];
	}
	uint64_t ba_pa = area, dt_pa = area + PAGE, mm_pa = area + 5 * PAGE, gdt_pa = area + 6 * PAGE;
	uint64_t rtdata_pa = area + 7 * PAGE, rtcode_pa = area + 8 * PAGE, end = area + 9 * PAGE;
	memset(gpa(area), 0, end - area);

	/* EFI runtime services: every call returns EFI_UNSUPPORTED. */
	static const uint8_t unsupported[] = {0x48, 0xb8, 3, 0, 0, 0, 0, 0, 0, 0x80, 0xc3};
	static const uint8_t not_found[] = {0x48, 0xb8, 14, 0, 0, 0, 0, 0, 0, 0x80, 0xc3};
	static const uint8_t success[] = {0x31, 0xc0, 0xc3};
	/* QueryVariableInfo (MS ABI): 64 KB of storage, 32 KB free, 4 KB per variable */
	static const uint8_t query[] = {0x48, 0xc7, 0x02, 0, 0, 1, 0, 0x49, 0xc7, 0x00, 0, 0x80, 0, 0,
	    0x49, 0xc7, 0x01, 0, 0x10, 0, 0, 0x31, 0xc0, 0xc3};
	memcpy(gpa(rtcode_pa), unsupported, sizeof(unsupported));
	memcpy((uint8_t *)gpa(rtcode_pa) + 0x10, not_found, sizeof(not_found));
	memcpy((uint8_t *)gpa(rtcode_pa) + 0x20, success, sizeof(success));
	memcpy((uint8_t *)gpa(rtcode_pa) + 0x30, query, sizeof(query));
	uint64_t stub_va = KERNEL_BASE | rtcode_pa;

	uint8_t *rt = gpa(rtdata_pa);
	uint64_t st_pa = rtdata_pa, rts_pa = rtdata_pa + 0x100, cfg_pa = rtdata_pa + 0x200, vendor_pa = rtdata_pa + 0x300;
	uint8_t acpi20[16], smbios[16];
	guid(acpi20, 0x8868e871, 0xe4f1, 0x11d3, 0xbc220080c73c8881ull);
	guid(smbios, 0xeb9d2d31, 0x2d88, 0x11d3, 0x9a160090273fc14dull);
	memcpy(rt + 0x200, acpi20, 16);
	*(uint64_t *)(rt + 0x210) = ACPI_RSDP;
	memcpy(rt + 0x218, smbios, 16);
	*(uint64_t *)(rt + 0x228) = SMBIOS_EP;
	static const char vendor[] = "uvm";
	for (size_t i = 0; i < sizeof(vendor); i++)
		((uint16_t *)(rt + 0x300))[i] = (uint8_t)vendor[i];

	uint64_t *rts = (uint64_t *)(rt + 0x100);
	rts[0] = 0x56524553544e5552ull;
	((uint32_t *)rts)[2] = 0x00020046;
	((uint32_t *)rts)[3] = 24 + 14 * 8;
	for (int i = 0; i < 14; i++)
		rts[3 + i] = stub_va;
	/* an empty NVRAM: GetVariable and GetNextVariableName find nothing, SetVariable drops it */
	rts[3 + 6] = stub_va + 0x10;
	rts[3 + 7] = stub_va + 0x10;
	rts[3 + 8] = stub_va + 0x20;
	rts[3 + 13] = stub_va + 0x30;
	((uint32_t *)rts)[4] = crc32(rts, 24 + 14 * 8);

	uint64_t *sys = (uint64_t *)rt;
	sys[0] = 0x5453595320494249ull;
	((uint32_t *)sys)[2] = 0x00020046;
	((uint32_t *)sys)[3] = 120;
	sys[3] = KERNEL_BASE | vendor_pa;
	((uint32_t *)sys)[8] = 0x10000;
	sys[11] = KERNEL_BASE | rts_pa;
	sys[13] = 2;
	sys[14] = KERNEL_BASE | cfg_pa;
	((uint32_t *)sys)[4] = crc32(sys, 120);

	/* Device tree. */
	struct dt t = {gpa(dt_pa), 0, 4 * PAGE};
	size_t root = dt_node(&t);
	dt_str(&t, root, "name", "/");
	dt_str(&t, root, "compatible", "ACPI");
	dt_str(&t, root, "model", "ACPI");
	size_t chosen = dt_child(&t, root, "chosen");
	dt_str(&t, chosen, "boot-uuid", config.uuid);
	dt_str(&t, chosen, "apfs-preboot-uuid", config.uuid);
	/* launchd reads this as hw.osenvironment: "upgrade" is its restore mode. */
	if (getenv("UVM_VMM_OSENV") != NULL)
		dt_str(&t, chosen, "osenvironment", getenv("UVM_VMM_OSENV"));
	dt_str(&t, chosen, "boot-args", config.cmdline);
	uint8_t seed[64];
	arc4random_buf(seed, sizeof(seed));
	dt_prop(&t, chosen, "random-seed", seed, sizeof(seed));
	dt_str(&t, chosen, "boot-file", "boot\\System\\Library\\KernelCollections\\BootKernelExtensions.kc");
	dt_prop(&t, chosen, "bootroot-active", "", 0);
	dt_u32(&t, chosen, "wake-failure", 0xffffffff);
	dt_str(&t, chosen, "booter-name", "uvm-vmm");
	dt_str(&t, chosen, "booter-version", "1");
	dt_u32(&t, chosen, "boot-kernelcache-adler32", 0);
	dt_u32(&t, chosen, "machine-signature", 0);
	if (fresh == NULL || *fresh != '0')
		dt_u32(&t, chosen, "uvm-fresh-memory", 1);
	size_t map = dt_child(&t, chosen, "memory-map");
	if (disk[1] != 0)
		dt_prop(&t, map, "RAMDisk", disk, sizeof(disk));
	size_t efi = dt_child(&t, root, "efi");
	dt_utf16(&t, efi, "firmware-vendor", vendor);
	dt_u32(&t, efi, "firmware-revision", 0x10000);
	dt_str(&t, efi, "firmware-abi", "EFI64");
	dt_u32(&t, dt_child(&t, efi, "kernel-compatibility"), "x86_64", 1);
	dt_u64(&t, dt_child(&t, efi, "runtime-services"), "table", rts_pa);
	size_t cfg = dt_child(&t, efi, "configuration-table");
	dt_config_table(&t, cfg, "8868E871-E4F1-11D3-BC22-0080C73C8881", acpi20, ACPI_RSDP, "ACPI_20");
	dt_config_table(&t, cfg, "EB9D2D31-2D88-11D3-9A16-0090273FC14D", smbios, SMBIOS_EP, NULL);
	size_t plat = dt_child(&t, efi, "platform");
	dt_utf16(&t, plat, "Model", "iMac19,1");
	dt_utf16(&t, plat, "SystemSerialNumber", "W00000000001");
	dt_str(&t, plat, "board-id", "Mac-AA95B1DDAB278B95");
	dt_prop(&t, plat, "board-rev", "\x07", 1);
	dt_u64(&t, plat, "StartupPowerEvents", 0);
	dt_u64(&t, plat, "InitialTSC", 0);
	dt_u64(&t, plat, "FSBFrequency", FSB_FREQUENCY);
	dt_u32(&t, plat, "DevicePathsSupported", 1);
	dt_prop(&t, plat, "REV", "\x02\x46\x0f\x00\x00\x12", 6);
	dt_str(&t, plat, "RBr", "j138_9");
	dt_str(&t, plat, "RPlt", "j138");
	/*
	 * The kernel derives IOPlatformUUID from system-id, and Apple's build
	 * waits for that resource before it frees the boot-only segments.
	 * UVM_VMM_SYSTEM_ID=32 hex digits keeps it stable; it is random otherwise.
	 */
	uint8_t sysid[16];
	const char *sid = getenv("UVM_VMM_SYSTEM_ID");
	arc4random_buf(sysid, sizeof(sysid));
	for (int i = 0; sid && strlen(sid) == 32 && i < 16; i++)
		sscanf(sid + 2 * i, "%2hhx", &sysid[i]);
	dt_prop(&t, plat, "system-id", sysid, sizeof(sysid));

	/* EFI memory map. */
	struct efi_memory_range *mm = gpa(mm_pa);
	int n = 0;
#define RANGE(t_, a_, b_, attr_, virt_) do { mm[n].type = (t_); mm[n].phys = (a_); \
	mm[n].pages = ((b_) - (a_)) / PAGE; mm[n].attr = (attr_); mm[n].virt = (virt_); n++; } while (0)
	RANGE(7, 0, 0xa0000, 0xf, 0);
	RANGE(0, 0xa0000, kaddr, 0xf, 0);
	RANGE(2, kaddr, rtdata_pa, 0xf, 0);
	RANGE(6, rtdata_pa, rtcode_pa, 0x800000000000000full, KERNEL_BASE | rtdata_pa);
	RANGE(5, rtcode_pa, end, 0x800000000000000full, KERNEL_BASE | rtcode_pa);
	RANGE(7, end, lowmem, 0xf, 0);
	if (xh_vm_get_highmem_size())
		RANGE(7, 0x100000000ull, 0x100000000ull + xh_vm_get_highmem_size(), 0xf, 0);
#undef RANGE

	struct boot_args *ba = gpa(ba_pa);
	ba->Revision = 1;
	ba->Version = 2;
	ba->efiMode = 64;
	ba->flags = 0x79;
	snprintf(ba->CommandLine, sizeof(ba->CommandLine), "%s", config.cmdline);
	ba->MemoryMap = (uint32_t)mm_pa;
	ba->MemoryMapSize = (uint32_t)(n * sizeof(*mm));
	ba->MemoryMapDescriptorSize = sizeof(*mm);
	ba->MemoryMapDescriptorVersion = 1;
	ba->deviceTreeP = (uint32_t)dt_pa;
	ba->deviceTreeLength = (uint32_t)t.len;
	ba->kaddr = (uint32_t)kaddr;
	ba->ksize = (uint32_t)(end - kaddr);
	ba->efiRuntimeServicesPageStart = (uint32_t)(rtdata_pa / PAGE);
	ba->efiRuntimeServicesPageCount = 2;
	ba->efiRuntimeServicesVirtualPageStart = (KERNEL_BASE | rtdata_pa) / PAGE;
	ba->efiSystemTable = (uint32_t)st_pa;
	ba->PhysicalMemorySize = lowmem + xh_vm_get_highmem_size();
	ba->FSBFrequency = FSB_FREQUENCY;
	ba->pciConfigSpaceBaseAddress = 0xe0000000;
	ba->pciConfigSpaceEndBusNumber = 255;
	ba->csrActiveConfig = 0xfef;
	ba->Video.v_display = 2;
	ba->KC_hdrs_vaddr = mh_vm;

	uint64_t *gdt = gpa(gdt_pa);
	gdt[1] = 0x00cf9a000000ffffull;
	gdt[2] = 0x00cf92000000ffffull;

	xh_vcpu_reset(0);
	xh_vm_set_desc(0, VM_REG_GUEST_GDTR, gdt_pa, 0x17, 0);
	xh_vm_set_desc(0, VM_REG_GUEST_CS, 0, 0xffffffff, 0xc09b);
	xh_vm_set_desc(0, VM_REG_GUEST_DS, 0, 0xffffffff, 0xc093);
	xh_vm_set_desc(0, VM_REG_GUEST_ES, 0, 0xffffffff, 0xc093);
	xh_vm_set_desc(0, VM_REG_GUEST_FS, 0, 0xffffffff, 0xc093);
	xh_vm_set_desc(0, VM_REG_GUEST_GS, 0, 0xffffffff, 0xc093);
	xh_vm_set_desc(0, VM_REG_GUEST_SS, 0, 0xffffffff, 0xc093);
	xh_vm_set_register(0, VM_REG_GUEST_CS, 0x8);
	xh_vm_set_register(0, VM_REG_GUEST_DS, 0x10);
	xh_vm_set_register(0, VM_REG_GUEST_ES, 0x10);
	xh_vm_set_register(0, VM_REG_GUEST_FS, 0x10);
	xh_vm_set_register(0, VM_REG_GUEST_GS, 0x10);
	xh_vm_set_register(0, VM_REG_GUEST_SS, 0x10);
	xh_vm_set_register(0, VM_REG_GUEST_CR0, 0x21);
	xh_vm_set_register(0, VM_REG_GUEST_RFLAGS, 0x2);
	xh_vm_set_register(0, VM_REG_GUEST_RAX, ba_pa);
	xh_vm_set_register(0, VM_REG_GUEST_RIP, entry);

	munmap((void *)(uintptr_t)kc, (size_t)st.st_size);
	close(fd);
	fprintf(stderr, "kcboot: kernel collection at %#llx-%#llx, boot_args at %#llx, %d memory ranges, device tree %zu bytes\n",
	    (unsigned long long)kaddr, (unsigned long long)(hi - KERNEL_BASE), (unsigned long long)ba_pa, n, t.len);
	return entry;
}
