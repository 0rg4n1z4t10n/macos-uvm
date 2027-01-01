/*
 * Direct boot of an x86_64 macOS kernel collection, without firmware or boot
 * loader: what boot.efi would do, reduced to what a VM needs.
 *
 *   -f kcboot,KC,BOOT_UUID[,BOOT_ARGS]
 *
 * KC is a BootKernelExtensions.kc (MH_FILESET), placed at its link address,
 * so the kernel's own relocations have nothing to do; the kernel applies the
 * kexts' chained fixups itself from KC_hdrs_vaddr (i386_slide_and_rebase_image).
 * Up to macOS 10.15 it is one MH_EXECUTE with the kexts in __PRELINK_TEXT instead,
 * unpacked by vmm/tools/unpack-kernel.py; there the kernel moves the kexts itself.
 * BOOT_UUID is the APFS volume group UUID boot.efi passes as boot-uuid (the
 * name of the collection's folder in the Preboot volume), or media= and the UUID of
 * the root's partition. The kernel is entered at _pstart in 32-bit protected
 * mode with paging off and boot_args in %eax, as osfmk/x86_64/start.s expects.
 * Its device tree, EFI memory map and EFI system table follow what boot.efi
 * hands over (vmm/tools/kentry.py shows a captured one); EFI runtime services
 * are stubs: an empty NVRAM, EFI_UNSUPPORTED for the rest. ACPI and SMBIOS tables are uvm-vmm's
 * own (acpitbl.c, smbiostbl.c).
 */

#include <errno.h>
#include <limits.h>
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
#ifdef __APPLE__
#include <mach-o/dyld.h>
#define NANOSECONDS(st, which) ((st)->st_##which##timespec.tv_nsec)
#else
#define NANOSECONDS(st, which) ((st)->st_##which##tim.tv_nsec)
#endif
#include <xhyve/uvm_threads.h>
#include <xhyve/fbuf.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/firmware/kcboot.h>
#include <xhyve/firmware/kcprep.h>
#include <xhyve/firmware/kctrim.h>
#include <xhyve/firmware/nvram.h>
#include <xhyve/firmware/ready.h>
#include <xhyve/marks.h>
#include <xhyve/support/misc.h>

uint64_t uvm_host_tsc_hz(void);

#define KERNEL_BASE 0xffffff8000000000ull
#define MH_EXECUTE 2
#define MH_FILESET 12
#define PAGE 0x1000ull
#define ACPI_RSDP 0xf2400ull
#define SMBIOS_EP 0xf1000ull
#define LC_SEGMENT_64 0x19
#define LC_SYMTAB 0x2
#define LC_UNIXTHREAD 0x5
#define LC_FILESET_ENTRY 0x80000035
#define FSB_FREQUENCY (UVM_APIC_HZ / 1000 * 1000)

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

/* What a kernel of 10.6 takes, the last one with version 1 (pexpert/i386/boot.h). */
struct boot_args_1 {
	uint16_t Revision, Version;
	char CommandLine[1024];
	uint32_t MemoryMap, MemoryMapSize, MemoryMapDescriptorSize, MemoryMapDescriptorVersion;
	uint32_t Video[6];
	uint32_t deviceTreeP, deviceTreeLength;
	uint32_t kaddr, ksize;
	uint32_t efiRuntimeServicesPageStart, efiRuntimeServicesPageCount, efiSystemTable;
	uint8_t efiMode, reserved_1[3];
	uint32_t reserved_2;
	uint32_t performanceDataStart, performanceDataSize;
	uint64_t efiRuntimeServicesVirtualPageStart;
	uint32_t reserved_3[2];
};

_Static_assert(__builtin_offsetof(struct boot_args_1, efiMode) == 1096 && sizeof(struct boot_args_1) == 1128, "boot_args of version 1");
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

/* "kern.maxvnodes=20000 kern.maxkfsevents=512": numbers that the kernel asks for by name (PE_get_default). */
static void
dt_defaults(struct dt *t, size_t node, const char *list)
{
	char name[32];
	int value, used;

	for (; sscanf(list, "%31[^= ]=%i%n", name, &value, &used) == 2; list += used + 1) {
		dt_u32(t, node, name, (uint32_t)value);
		if (list[used] != ' ')
			return;
	}
	fprintf(stderr, "kcboot: UVM_VMM_DEFAULTS isn't \"NAME=NUMBER NAME=NUMBER\": %s\n", list);
	exit(1);
}

/*
 * UVM_VMM_SECURE=1 gives the guest the stock kernel's checks: every change of ours that weakens one is left out, whatever the switch
 * for that change says. A new change of that kind goes through weakens(). Boot arguments that turn checks off are dropped from the line.
 */
static bool
secure(void)
{
	const char *v = getenv("UVM_VMM_SECURE");
	return v != NULL && strcmp(v, "1") == 0;
}

static bool
weakens(const char *name)
{
	const char *v = getenv(name);
	return v != NULL && *v == '1' && !secure();
}

static char *
stock_checks(const char *cmdline)
{
	static const char *const off[] = {"amfi", "-amfi", "cs_enforcement_disable", "cs_debug", "-no_compat_check"};
	char *out = calloc(1, strlen(cmdline) + 1), *copy = strdup(cmdline), *word, *rest = copy;

	while ((word = strsep(&rest, " ")) != NULL) {
		bool drop = *word == '\0';
		for (size_t i = 0; i < sizeof(off) / sizeof(off[0]) && !drop; i++)
			drop = strncmp(word, off[i], strlen(off[i])) == 0;
		if (drop) {
			if (*word != '\0')
				fprintf(stderr, "kcboot: %s left out for UVM_VMM_SECURE=1\n", word);
			continue;
		}
		if (*out != '\0')
			strcat(out, " ");
		strcat(out, word);
	}
	free(copy);
	return out;
}

/* For a check that is off unless its switch is 1: UVM_VMM_AMFI=1 lets macOS's code signing driver decide about each program, which needs amfid for programs signed by a developer. */
static bool
weakens_unless(const char *name)
{
	const char *v = getenv(name);
	return (v == NULL || atoi(v) == 0) && !secure();
}

static void
add_argument(const char *argument)
{
	static char line[1024];
	size_t used;

	if (config.cmdline != line)
		snprintf(line, sizeof(line), "%s", config.cmdline);
	used = strlen(line);
	snprintf(line + used, sizeof(line) - used, "%s%s", used ? " " : "", argument);
	config.cmdline = line;
}

int
kcboot_init(char *kc, char *uuid, char *cmdline)
{

	if (kc == NULL || uuid == NULL)
		return 1;
	config.kc = kc;
	config.uuid = uuid;
	config.cmdline = cmdline ? cmdline : "";
	if (secure()) {
		config.cmdline = stock_checks(config.cmdline);
		fprintf(stderr, "kcboot: UVM_VMM_SECURE=1: SIP on but for system files, code signing decided by AMFI, NETKEY kept for the network; a base made without "
		    "mkbase.sh's SECURE=1 keeps its own changes (docs/boot-decisions.md)\n");
	} else if (weakens_unless("UVM_VMM_AMFI") && strstr(config.cmdline, "amfi") == NULL)
		add_argument("amfi_get_out_of_my_way=1");
	if (weakens("UVM_VMM_FIXED_ADDRESSES") && strstr(config.cmdline, "-disable_aslr") == NULL)
		add_argument("-disable_aslr");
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
	if (((const uint32_t *)kc)[3] == MH_EXECUTE)
		return kc;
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
 * pmap_init() zeroes its tables, about 1% of memory. Here they are zero already. From late macOS 12 on it asks for them with
 * KMA_NOFAIL | KMA_ZERO | KMA_KOBJECT | KMA_PERMANENT (a movl to %ecx, then a call), whose values have changed twice; KMA_ZERO goes.
 * Before that it calls memset or bzero, once: that call goes.
 * Only the loaded copy changes, and only if there is exactly one such place.
 */
static void
skip_zeroing(const uint8_t *kc, size_t kc_size)
{
	static const uint8_t flags[][5] = {
	    {0xb9, 0x81, 0x01, 0x20, 0x00},	/* 15.4 on */
	    {0xb9, 0x41, 0x01, 0x10, 0x00},	/* later 13 to 15.3 */
	    {0xb9, 0x41, 0x01, 0x01, 0x00},	/* later 12, 13.0 */
	}, nop[] = {0x0f, 0x1f, 0x44, 0x00, 0x00};
	static const char *const clear[] = {"_memset", "_bzero", "___bzero"};
	uint64_t start, end, to[3], unused;
	uint8_t *place = NULL;
	int found = 0, targets = 0;

	if (!symbol_range(kc, kc_size, "_pmap_init", &start, &end) || start < KERNEL_BASE ||
	    end - KERNEL_BASE > lowmem || end - start > 0x10000) {
		fprintf(stderr, "kcboot: no pmap_init symbol, kernel left as it is\n");
		return;
	}
	uint8_t *p = gpa(start - KERNEL_BASE);
	for (uint64_t i = 0; i + sizeof(flags[0]) + 8 <= end - start; i++)
		for (int f = 0; f < 3; f++)
			if (memcmp(p + i, flags[f], sizeof(flags[f])) == 0 && memchr(p + i + sizeof(flags[f]), 0xe8, 8) != NULL) {
				place = p + i;
				found++;
			}
	if (found == 1)
		place[1] = 0x01;
	if (found == 0) {
		for (int i = 0; i < 3; i++)
			if (symbol_range(kc, kc_size, clear[i], &to[targets], &unused))
				targets++;
		for (uint64_t i = 0; i + 5 <= end - start; i++)
			for (int t = 0; t < targets && p[i] == 0xe8; t++) {
				int32_t offset;
				memcpy(&offset, p + i + 1, 4);
				if (start + i + 5 + (uint64_t)(int64_t)offset == to[t]) {
					place = p + i;
					found++;
					break;
				}
			}
		if (found == 1)
			memcpy(place, nop, sizeof(nop));
	}
	fprintf(stderr, "kcboot: pmap_init's zeroing found %d times, %s\n", found, found == 1 ? "taken out" : "kernel left as it is");
}

/*
 * The kernel asks opendirectoryd who is in which group when a user other than root looks up a path. As long as no opendirectoryd has said that it answers,
 * kauth_resolver_submit sleeps half a second and then goes on without an answer, for each question anew. In the recoveries of 10.11 and 10.12 it never says so,
 * and the window server and the font service sleep for 3 to 4 s in all. The sleep is there for a machine whose one processor such a program could keep from
 * opendirectoryd. Without it the same answer comes at once. UVM_VMM_GROUPS_WAIT=1 leaves it in.
 */
static void
no_wait_for_groups(const uint8_t *kc, size_t kc_size)
{
	static const uint8_t returns_0[5] = {0x31, 0xc0, 0x0f, 0x1f, 0x00};
	static const char why[] = "kr_submit";
	const uint64_t around = 256 << 10;
	uint64_t near, sleep, unused;
	int found = 0;

	/* The function has no name in Apple's kernels, so it is known by what it tells tsleep, and it lies in the same source file as one that has a name. */
	if (symbol_range(kc, kc_size, "_tsleep", &sleep, &unused) && symbol_range(kc, kc_size, "_kauth_cred_ismember_gid", &near, &unused) &&
	    near >= KERNEL_BASE + around && near + around - KERNEL_BASE <= lowmem) {
		uint8_t *first = gpa(near - around - KERNEL_BASE), *last = first + 2 * around - 5;
		for (uint8_t *p = first + 64; p < last; p++) {
			int32_t offset;
			memcpy(&offset, p + 1, 4);
			if (p[0] != 0xe8 || near - around + (uint64_t)(p - first) + 5 + (uint64_t)(int64_t)offset != sleep)
				continue;
			for (uint8_t *lea = p - 64; lea <= p - 7; lea++) {
				memcpy(&offset, lea + 3, 4);
				const uint64_t text = near - around + (uint64_t)(lea - first) + 7 + (uint64_t)(int64_t)offset - KERNEL_BASE;
				if ((lea[0] & 0xfb) == 0x48 && lea[1] == 0x8d && (lea[2] & 0xc7) == 5 && text + sizeof(why) <= lowmem && memcmp(gpa(text), why, sizeof(why)) == 0) {
					memcpy(p, returns_0, sizeof(returns_0));
					found++;
					break;
				}
			}
		}
	}
	fprintf(stderr, "kcboot: the wait for who is in a group found %d times%s\n", found, found > 0 ? ", taken out" : "");
}

static bool
left_out(const char *name)
{
	const char *v = getenv(name);
	return v != NULL && strcmp(v, "0") == 0 && !secure();
}

static int
kernel_version(const uint8_t *kc, size_t kc_size)
{
	uint64_t text, end;

	if (!symbol_range(kc, kc_size, "_version", &text, &end) || text < KERNEL_BASE || text + 32 - KERNEL_BASE > lowmem ||
	    memcmp(gpa(text - KERNEL_BASE), "Darwin Kernel Version ", 22) != 0)
		return 0;
	return atoi((const char *)gpa(text - KERNEL_BASE) + 22);
}

static bool
starts_with(const uint8_t *kc, size_t kc_size, const char *name, const void *code, size_t size)
{
	uint64_t start, end;

	if (!symbol_range(kc, kc_size, name, &start, &end) || start < KERNEL_BASE || end - KERNEL_BASE > lowmem || end - start < size)
		return false;
	memcpy(gpa(start - KERNEL_BASE), code, size);
	return true;
}

/*
 * UVM_VMM_DTRACE=0: the kernel looks for the static probes of DTrace in its table of symbols at each start, and for each of them goes through the whole
 * table to find the function it is in: 57 ms of 10.15.7's start on the engine. Without it DTrace has no probes of the provider sdt; its others stay.
 */
static void
no_static_probes(const uint8_t *kc, size_t kc_size)
{
	static const uint8_t ret[] = {0xc3};
	const bool done = starts_with(kc, kc_size, "_sdt_early_init", ret, sizeof(ret)) || starts_with(kc, kc_size, "_sdt_init", ret, sizeof(ret));
	fprintf(stderr, "kcboot: DTrace's static probes %s\n", done ? "left out" : "not found, kernel left as it is");
}

/*
 * UVM_VMM_PAGE_CHECKS=0: each page of signed code counts as checked, and as good, when a program first touches it. The kernel hashes it otherwise, 4 % of
 * all the work in a start of 10.15.7 on the engine. A program whose code was changed on the disk then runs. The signature itself is still checked.
 * Which argument says where "changed" goes to depends on the version.
 */
static void
no_page_checks(const uint8_t *kc, size_t kc_size)
{
	static const uint8_t range[] = {0x41, 0xc7, 0x01, 0, 0, 0, 0, 0xb8, 1, 0, 0, 0, 0xc3}, page[] = {0x41, 0xc7, 0x00, 0, 0, 0, 0, 0xb8, 1, 0, 0, 0, 0xc3},
	    old_page[] = {0xc7, 0x01, 0, 0, 0, 0, 0xb8, 1, 0, 0, 0, 0xc3};
	const int version = kernel_version(kc, kc_size);
	bool done = false;

	if (version >= 16 && version <= 19)
		done = starts_with(kc, kc_size, "_cs_validate_range", range, sizeof(range));
	else if (version >= 12 && version <= 15)
		done = starts_with(kc, kc_size, "_cs_validate_page", page, sizeof(page));
	else if (version >= 10 && version <= 11)
		done = starts_with(kc, kc_size, "_cs_validate_page", old_page, sizeof(old_page));
	fprintf(stderr, "kcboot: the check of each page of signed code %s\n", done ? "left out" : "not known in this kernel, left as it is");
}

/*
 * UVM_VMM_SET=NAME=VALUE[,...]: 32-bit variables of the kernel that have another value than 0 from the start in the loaded copy.
 * NAME=OLD:VALUE for one that isn't 0 there.
 */
static void
set_variables(const uint8_t *kc, size_t kc_size, const char *list)
{
	char name[64] = "_";
	unsigned value, old;
	uint64_t start, end;
	int used, more;

	for (; sscanf(list, "%60[^=,]=%u%n", name + 1, &value, &used) == 2; list += used, list += *list == ',') {
		old = 0;
		if (list[used] == ':') {
			old = value;
			if (sscanf(list + used, ":%u%n", &value, &more) != 1)
				break;
			used += more;
		}
		if (symbol_range(kc, kc_size, name, &start, &end) && start >= KERNEL_BASE && start % 4 == 0 &&
		    end - start >= 4 && start + 4 - KERNEL_BASE <= lowmem && *(uint32_t *)gpa(start - KERNEL_BASE) == old) {
			*(uint32_t *)gpa(start - KERNEL_BASE) = value;
			fprintf(stderr, "kcboot: %s = %u\n", name + 1, value);
		} else
			fprintf(stderr, "kcboot: %s left as it is\n", name + 1);
	}
}

/*
 * UVM_VMM_FIXED_ADDRESSES=1: every program and its loader come to the same addresses at each start, and so do the shared libraries up to 10.15, whose loader
 * reads -disable_aslr itself if SIP's flags have 0x10, Apple's own installations. =start, or a number like 0x5c71: programs keep their random addresses, but
 * the kernel draws them once and not for each new process. "start" draws anew at each start of the VM, a number stands for the same addresses at each start
 * with it. Whoever knows where a program lies in one process then knows it for others that run the same program. An emulator can use its translations of a
 * program again either way. Both weaken a protection inside the VM.
 *
 * _load_machfile draws a number for each address and takes its low bits as pages, 0 being the address in the file. The number comes from _random up to 10.9,
 * and from _read_random into a variable up to 10.14. 10.15 has that function inlined: it calls the generator through a pointer that is set later.
 */
static void
program_addresses(const uint8_t *kc, size_t kc_size, const char *which)
{
	static const uint8_t four_rsi[] = {0xbe, 4, 0, 0, 0, 0xe8}, four_rdx[] = {0xba, 4, 0, 0, 0, 0xff, 0x15};
	const bool fixed = strcmp(which, "1") == 0;
	uint64_t start, end, random = 0, read_random = 0, unused, seed = strtoull(which, NULL, 0);
	int found = 0;

	if (strcmp(which, "start") == 0)
		arc4random_buf(&seed, sizeof(seed));
	symbol_range(kc, kc_size, "_random", &random, &unused);
	symbol_range(kc, kc_size, "_read_random", &read_random, &unused);
	if (symbol_range(kc, kc_size, "_load_machfile", &start, &end) && start >= KERNEL_BASE && end - KERNEL_BASE <= lowmem && end - start >= 16 && end - start < 1 << 16)
		for (uint8_t *first = gpa(start - KERNEL_BASE), *p = first, *last = p + (end - start) - 11; p <= last; p++) {
			const int at = p[0] == 0xe8 ? 1 : memcmp(p, four_rsi, sizeof(four_rsi)) == 0 ? 6 : 0;
			int32_t offset;

			seed = (seed ^ seed >> 30) * 0xbf58476d1ce4e5b9ull + 0x9e3779b97f4a7c15ull;
			const uint32_t value = fixed ? 0 : (uint32_t)(seed >> 33);
			if (memcmp(p, four_rdx, sizeof(four_rdx)) == 0) {
				memcpy(p, "\xc7\x01", 2);	/* movl value, (%rcx) */
				memcpy(p + 2, &value, 4);
				memcpy(p + 6, "\x0f\x1f\x44\0\0", 5);
				found++;
			}
			if (at == 0)
				continue;
			memcpy(&offset, p + at, 4);
			const uint64_t to = start + (uint64_t)(p - first) + (uint64_t)at + 4 + (uint64_t)(int64_t)offset;
			if (at == 1 && to == random) {
				p[0] = 0xb8;			/* movl value, %eax */
				memcpy(p + 1, &value, 4);
				found++;
			} else if (at == 6 && to == read_random) {
				memcpy(p, "\xc7\x07", 2);	/* movl value, (%rdi) */
				memcpy(p + 2, &value, 4);
				memcpy(p + 6, "\x0f\x1f\x40\0", 4);
				found++;
			}
		}
	fprintf(stderr, "kcboot: programs' addresses are %s, %d places\n", fixed ? "the same at each start" : "drawn once", found);
}

/*
 * The kernel checks that one signature covers each mapped part of the library cache. An image made with
 * CACHE_HASHES=later (vmm/hostbase/hostfs.c) has a small one for the first program and hands over the full one after the first
 * command. The check is off until the guest's agent first calls, before it takes a command; process 1's programs are all that ran by then.
 * UVM_VMM_CACHE_LATER=1 turns it off for such an image, which uvm-start and direct-boot.sh set when image.json says "cache_hashes": "later",
 * hostbase.sh's default; without it the check stays on, for an image with one signature.
 */
static volatile uint32_t *cache_check;

bool kcboot_clock_by_ratio;
static int darwin;	/* the kernel's major version, 0 if it doesn't say */

static void
cache_check_off(const uint8_t *kc, size_t kc_size)
{
	uint64_t start, end;

	if (symbol_range(kc, kc_size, "_cs_system_enforcement_enable", &start, &end) && start >= KERNEL_BASE && start % 4 == 0 &&
	    start + 4 - KERNEL_BASE <= lowmem && *(uint32_t *)gpa(start - KERNEL_BASE) == 1) {
		cache_check = gpa(start - KERNEL_BASE);
		*cache_check = 0;
	} else
		fprintf(stderr, "kcboot: the check of the library cache's signature stays on\n");
}

void
kcboot_guest_called(void)
{
	if (cache_check == NULL)
		return;
	*cache_check = 1;
	cache_check = NULL;
	fprintf(stderr, "kcboot: the check of the library cache's signature is on\n");
}

/* The one call in the code from START to END that goes to TARGET. */
static uint8_t *call_to(uint64_t start, uint64_t end, uint64_t target);

/*
 * With a signature in two parts, programs run before the kernel has the hash of every page of the library cache. The kernel judges a fault in
 * the cache by the shared region's own map, which always enforces signatures: code without a hash counts as a violation, and that ends
 * programs with CS_KILL and CS_HARD, such as many of Apple's. That one map stops enforcing, so a page without a hash is taken, and a page that
 * differs from its hash still ends them. uvm.hold=0 tells process 1 that commands needn't wait for the second part.
 * UVM_VMM_KILL_UNSIGNED=1 and UVM_VMM_SECURE=1 leave the map alone; commands then wait.
 */
static bool
pages_before_their_hash(const uint8_t *kc, size_t kc_size)
{
	static const uint8_t yes[] = {0xbe, 1, 0, 0, 0};
	static const char *const makers[] = {"_vm_shared_region_lookup", "_vm_shared_region_create"};
	static const char *const setters[] = {"_pmap_set_vm_map_cs_enforced", "_vm_map_cs_enforcement_set"};
	uint64_t start, end, set, set_end;
	uint8_t *call;

	if (!weakens_unless("UVM_VMM_KILL_UNSIGNED"))
		return false;
	for (int i = 0; i < 4; i++) {
		bool maker = symbol_range(kc, kc_size, makers[i / 2], &start, &end), setter = symbol_range(kc, kc_size, setters[i % 2], &set, &set_end);

		if (!maker || !setter || start < KERNEL_BASE || end - KERNEL_BASE > lowmem || (call = call_to(start, end, set)) == NULL) {
			fprintf(stderr, "kcboot: %s -> %s: %s\n", makers[i / 2], setters[i % 2], !maker ? "no maker" : !setter ? "no setter" : "no call");
			continue;
		}
		for (int back = sizeof(yes); back <= 16; back++)
			if (memcmp(call - back, yes, sizeof(yes)) == 0) {
				call[1 - back] = 0;
				return true;
			}
		fprintf(stderr, "kcboot: %s -> %s: the 16 bytes before the call:", makers[i / 2], setters[i % 2]);
		for (int back = 16; back > 0; back--)
			fprintf(stderr, " %02x", call[-back]);
		fprintf(stderr, "\n");
	}
	fprintf(stderr, "kcboot: commands wait for the library cache's whole signature\n");
	return false;
}

static void
commands_first(void)
{
	if (strstr(config.cmdline, "uvm.hold=") == NULL)
		add_argument("uvm.hold=0");
}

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
		*start = vmaddr;
		/* Past what an earlier change has put there. */
		for (end = (end + 15) & ~15ull; end > inside && end + size <= vmaddr + vmsize && end + size - KERNEL_BASE <= lowmem;) {
			size_t n = 0;
			for (const uint8_t *p = gpa(end - KERNEL_BASE); n < size && (p[n] == 0 || p[n] == 0xcc || p[n] == 0x90); n++)
				;
			if (n == size)
				return end;
			end = (end + n + 16) & ~15ull;
		}
		return 0;
	}
	return 0;
}

/*
 * With delay_above_gb the kernel sets up the remaining page structs right after it starts process 1, and the two
 * compete. vm_page_grab() takes pages that aren't set up yet when it runs low, so that work can wait: the call in
 * kernel_bootstrap_thread() first sleeps MS milliseconds. The few instructions for that go to the unused end of the
 * last page of the kernel's text.
 *
 * That thread has priority 95 and becomes the pageout daemon afterwards, so with PRIORITY the call starts a thread of
 * that priority for the work instead. If it can't, the kernel does as usual.
 */
static void
free_pages_later(const uint8_t *kc, size_t kc_size, uint32_t ms, uint32_t priority)
{
	/* push %rbp; mov %rsp, %rbp; mov $ms, %edi; call _IOSleep; pop %rbp; jmp _vm_free_delayed_pages */
	static const uint8_t same[] = {0x55, 0x48, 0x89, 0xe5, 0xbf, 0, 0, 0, 0, 0xe8, 0, 0, 0, 0, 0x5d, 0xe9, 0, 0, 0, 0};
	/*
	 * push %rbp; mov %rsp, %rbp; sub $16, %rsp; lea own(%rip), %rdi; xor %esi, %esi; mov $priority, %edx; lea -8(%rbp), %rcx;
	 * call _kernel_thread_start_priority; test %eax, %eax; jne 1f; mov -8(%rbp), %rdi; call _thread_deallocate; leave; ret;
	 * 1: leave; jmp _vm_free_delayed_pages; own: as above
	 */
	static const uint8_t starts[] = {0x55, 0x48, 0x89, 0xe5, 0x48, 0x83, 0xec, 0x10, 0x48, 0x8d, 0x3d, 0x25, 0, 0, 0, 0x31, 0xf6,
	    0xba, 0, 0, 0, 0, 0x48, 0x8d, 0x4d, 0xf8, 0xe8, 0, 0, 0, 0, 0x85, 0xc0, 0x75, 0x0b, 0x48, 0x8b, 0x7d, 0xf8,
	    0xe8, 0, 0, 0, 0, 0xc9, 0xc3, 0xc9, 0xe9, 0, 0, 0, 0};
	static const char *const names[] = {"_vm_free_delayed_pages", "_IOSleep", "_kernel_thread_start_priority", "_thread_deallocate"};
	uint8_t code[sizeof(starts) + sizeof(same)], *own = code + (priority != 0 ? sizeof(starts) : 0), *call;
	uint64_t at[4], end[4], text = 0, room;
	size_t size = (size_t)(own - code) + sizeof(same);
	int32_t to_room;

	for (int i = 0; i < (priority != 0 ? 4 : 2); i++)
		if (!symbol_range(kc, kc_size, names[i], &at[i], &end[i]) || at[i] < KERNEL_BASE || end[i] - KERNEL_BASE > lowmem) {
			fprintf(stderr, "kcboot: no symbol %s, pages are freed as usual\n", names[i]);
			return;
		}
	if ((room = text_end(kc, at[0], size, &text)) == 0 || (call = call_to(text, room, at[0])) == NULL) {
		fprintf(stderr, "kcboot: %s, pages are freed as usual\n", room == 0 ? "no room" : "no single call");
		return;
	}
#define TO(from, target) (memcpy((from), &(int32_t){ (int32_t)((target) - (room + (uint64_t)((from) - code) + 4)) }, 4))
	if (priority != 0) {
		memcpy(code, starts, sizeof(starts));
		memcpy(code + 18, &priority, 4);
		TO(code + 27, at[2]);
		TO(code + 40, at[3]);
		TO(code + 48, at[0]);
	}
	memcpy(own, same, sizeof(same));
	memcpy(own + 5, &ms, 4);
	TO(own + 10, at[1]);
	TO(own + 16, at[0]);
#undef TO
	to_room = (int32_t)(room - (text + (uint64_t)(call - (uint8_t *)gpa(text - KERNEL_BASE)) + 5));
	memcpy(gpa(room - KERNEL_BASE), code, size);
	memcpy(call + 1, &to_room, 4);
	fprintf(stderr, "kcboot: the remaining pages are freed %u ms later%s\n", ms, priority != 0 ? ", by a thread of their own" : "");
}

/*
 * With delay_above_gb, vm_free_delayed_pages_contig() sets up 1 GB of page structs at each request for contiguous
 * memory as long as less than 1 GB is free (VM_DELAY_PAGE_CHUNK), so the first disk driver waits for most of the
 * work that was put off. Here the chunk becomes 16 MB. The place is static, so the comparison with
 * vm_page_free_count tells it apart. In macOS 11 to 13 vm_page_grab_options() has the same number some 56 bytes behind
 * that count, and it stays.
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
	for (uint64_t i = 16; i + 20 <= end - text; i++) {
		uint32_t value;
		int32_t offset;
		bool near = false;
		memcpy(&value, p + i, 4);
		if (value != chunk && value != chunk - 1)
			continue;
		for (uint64_t j = i - 16; j < i + 16 && !near; j++) {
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

/*
 * UVM_VMM_FRESH_TABLES=1: vstart() zeroes the 500 page tables it sets aside for the kernel's first GB (ALLOCPAGES(NKPT):
 * movl $500 * 4096, %esi, then a call), of which a start uses few. They come after the boot arguments, where nothing has written.
 */
static void
skip_zeroing_tables(const uint8_t *kc, size_t kc_size)
{
	static const uint8_t code[] = {0xbe, 0x00, 0x40, 0x1f, 0x00};
	uint64_t start, end;
	uint8_t *place = NULL;
	int found = 0;

	if (symbol_range(kc, kc_size, "_vstart", &start, &end) && start >= KERNEL_BASE && end - KERNEL_BASE <= lowmem && end - start < 0x10000) {
		uint8_t *p = gpa(start - KERNEL_BASE);
		for (uint64_t i = 0; i + sizeof(code) + 12 <= end - start; i++)
			if (memcmp(p + i, code, sizeof(code)) == 0 && memchr(p + i + sizeof(code), 0xe8, 12) != NULL) {
				place = p + i;
				found++;
			}
	}
	if (found == 1)
		memset(place + 1, 0, 4);
	fprintf(stderr, "kcboot: zeroing of the first page tables found %d times, %s\n", found, found == 1 ? "taken out" : "left as it is");
}

/*
 * UVM_VMM_CLOCK_LATER=1: IOKitInitializeTime() waits up to 30 s each for the drivers of the clock and of the NVRAM. The clock's driver reads its
 * chip about 1,500 times first, two exits each, while the start waits. Both waits become 0 s, and process 1 sets the time from uvm.clock.
 * The 30 s are one mach_timespec_t on the stack, or nanoseconds in a register; Apple's build may hold the function inside bsd_init().
 */
static bool
clock_later(const uint8_t *kc, size_t kc_size)
{
	static const char *names[] = {"_IOKitInitializeTime", "_bsd_init"};
	static const uint8_t ns[] = {0x00, 0xac, 0x23, 0xfc, 0x06, 0, 0, 0};
	uint8_t *places[4];
	int found = 0, held = 0;

	for (size_t n = 0; n < 2 && found == 0; n++) {
		uint64_t start, end;
		int timespecs = 0, registers = 0;
		if (!symbol_range(kc, kc_size, names[n], &start, &end) || start < KERNEL_BASE || end - KERNEL_BASE > lowmem || end - start > 0x10000)
			continue;
		uint8_t *p = gpa(start - KERNEL_BASE);
		for (uint64_t i = 0; i + 16 <= end - start; i++) {
			int to = p[i] != 0xc7 ? 0 : p[i + 1] == 0x45 ? 3 : p[i + 1] == 0x85 ? 6 : p[i + 1] == 0x44 && p[i + 2] == 0x24 ? 4 : 0;
			uint8_t *place = NULL;
			if (to > 0 && memcmp(p + i + to, "\x1e\0\0", 4) == 0) {
				place = p + i + to;
				timespecs++;
			} else if ((p[i] & 0xfe) == 0x48 && (p[i + 1] & 0xf8) == 0xb8 && memcmp(p + i + 2, ns, sizeof(ns)) == 0) {
				place = p + i + 2;
				registers++;
			}
			if (place != NULL && held < 4)
				places[held++] = place;
		}
		fprintf(stderr, "kcboot: 30 s in %s: %d on the stack, %d in registers\n", names[n] + 1, timespecs, registers);
		found = timespecs == 1 && registers == 0 ? 1 : timespecs == 0 && registers <= 2 ? registers : -1;
	}
	for (int i = 0; i < found; i++)
		memset(places[i], 0, places[i][0] == 0x1e ? 4 : sizeof(ns));
	fprintf(stderr, "kcboot: the wait for the clock's driver %s\n", found > 0 ? "taken out" : "left as it is");
	return found > 0;
}

static void
tell_the_time(void)
{
	struct timeval now;
	char *line;

	gettimeofday(&now, NULL);
	if (asprintf(&line, "%s uvm.clock=%lld", config.cmdline, now.tv_sec * 1000LL + now.tv_usec / 1000) > 0)
		config.cmdline = line;
}

/*
 * Everything that the kernel's memory depends on, for ready.c: the VM's memory, the files, this program and the settings. A file counts as the same
 * only with the same inode and the same time of its last change, which no program can set, so a VM that has a copy of the collection needs a link instead.
 */
static char *
ready_key(const struct stat *kc, bool drop_linkedit)
{
	static const char *settings[] = {"TRIM", "LINKEDIT", "KEXTS", "DROP_CLASSES", "DROP_DRIVERS", "NOT_LOADED", "EARLY_CLASSES", "DEFAULTS", "BOOT_FLAGS", "FRESH_MEMORY",
	    "FRESH_TABLES", "FRESH_PANIC", "KEEP_KLD", "CLOCK_LATER", "WHOLE_NEST", "PAGES_LATER", "PAGES_PRIORITY", "PAGE_CHUNK", "FAST_IPI", "LAZY_TIMER", "SET", "SECURE", "FIXED_ADDRESSES", "GROUPS_WAIT", "DTRACE", "PAGE_CHECKS", "CACHE_LATER", "KILL_UNSIGNED", "AMFI", "COMMPAGE", "COMMPAGE_TEST"};
	struct stat self = {0}, kexts = {0};
	char program[4096] = "", *key = NULL;
	size_t size = 0;
	FILE *f = open_memstream(&key, &size);

#ifdef __APPLE__
	uint32_t length = sizeof(program);
	(void)_NSGetExecutablePath(program, &length);
#else
	strcpy(program, "/proc/self/exe");
#endif
	(void)stat(program, &self);
	if (getenv("UVM_VMM_KEXTS") != NULL)
		(void)stat(getenv("UVM_VMM_KEXTS"), &kexts);
	fprintf(f, "%zu %zu %d", xh_vm_get_lowmem_size(), xh_vm_get_highmem_size(), drop_linkedit);
	const struct stat *files[] = {kc, &self, &kexts};
	for (int i = 0; i < 3; i++)
		fprintf(f, " %llu:%llu:%lld:%lld.%09ld:%lld.%09ld", (unsigned long long)files[i]->st_dev, (unsigned long long)files[i]->st_ino,
		    (long long)files[i]->st_size, (long long)files[i]->st_mtime, NANOSECONDS(files[i], m), (long long)files[i]->st_ctime, NANOSECONDS(files[i], c));
	for (size_t i = 0; i < sizeof(settings) / sizeof(settings[0]); i++) {
		char name[64];
		snprintf(name, sizeof(name), "UVM_VMM_%s", settings[i]);
		fprintf(f, " %s=%s", settings[i], getenv(name) != NULL ? getenv(name) : "-");
	}
	fclose(f);
	return key;
}

/*
 * UVM_VMM_FRESH_PANIC=1: kdp_init() asks for 1 MB, zeroed, to keep the state of all threads in after a panic (KMA_DATA | KMA_ZERO). Without the zeroing
 * nothing writes to its 256 pages before a panic does.
 */
static void
skip_zeroing_panic(const uint8_t *kc, size_t kc_size)
{
	static const char *names[] = {"_kdp_init", "_debug_log_init"};
	uint64_t start, end;
	int found = 0;

	for (size_t n = 0; n < 2; n++) {
		if (!symbol_range(kc, kc_size, names[n], &start, &end) || start < KERNEL_BASE || end - KERNEL_BASE > lowmem || end - start > 0x2000)
			continue;
		uint8_t *p = gpa(start - KERNEL_BASE), *place = NULL;
		int here = 0;
		for (uint64_t i = 0; i + 5 <= end - start; i++)
			if (memcmp(p + i, "\xb9\x80\x80\0", 5) == 0) {
				place = p + i;
				here++;
			}
		if (here == 1)
			place[1] = 0;
		found += here == 1;
	}
	fprintf(stderr, "kcboot: the panic buffer isn't zeroed any more in %d places\n", found);
}

/*
 * UVM_VMM_WHOLE_NEST=1: the region for the library cache is 32 GB less 32 MB. For process 1 the kernel makes page tables for it, one page for each whole GB, but one
 * for each 2 MB of the rest: 496 pages that stay empty, since the cache takes 4 GB at the front. Here the region ends after 31 GB.
 */
static void
whole_nest(const uint8_t *kc, size_t kc_size)
{
	static const char *names[] = {"_vm_shared_region_create", "_vm_shared_region_lookup", "_vm_shared_region_enter"};
	static const uint8_t size[] = {0, 0, 0, 0xfe, 7, 0, 0, 0};

	for (size_t n = 0; n < 3; n++) {
		uint64_t start, end;
		int found = 0;
		if (!symbol_range(kc, kc_size, names[n], &start, &end) || start < KERNEL_BASE || end - KERNEL_BASE > lowmem || end - start > 0x4000)
			continue;
		uint8_t *p = gpa(start - KERNEL_BASE);
		for (uint64_t i = 0; i + 10 <= end - start; i++)
			if ((p[i] & 0xfe) == 0x48 && (p[i + 1] & 0xf8) == 0xb8 && memcmp(p + i + 2, size, sizeof(size)) == 0) {
				p[i + 5] = 0xc0;
				found++;
			}
		fprintf(stderr, "kcboot: size of the library cache's region in %s: %d times\n", names[n] + 1, found);
	}
}

/*
 * UVM_VMM_KEEP_KLD=1: OSKext::removeKextBootstrap() zeroes the start's own code and data (__KLD, __KLDDATA) and gives them back page by page,
 * with a message to every processor for each. It leaves out a segment whose size is 0.
 */
static void
keep_bootstrap(const uint8_t *kc)
{
	const uint8_t *lc = kc + 32;
	uint64_t header = 0, kept = 0;

	for (uint32_t i = 0; i < ((const uint32_t *)kc)[4]; i++, lc += ((const uint32_t *)lc)[1])
		if (((const uint32_t *)lc)[0] == LC_FILESET_ENTRY && strcmp((const char *)lc + *(const uint32_t *)(lc + 24), "com.apple.kernel") == 0)
			header = *(const uint64_t *)(lc + 8);
		else if (((const uint32_t *)kc)[3] == MH_EXECUTE && ((const uint32_t *)lc)[0] == LC_SEGMENT_64 && strncmp((const char *)lc + 8, "__TEXT", 16) == 0)
			header = *(const uint64_t *)(lc + 24);
	if (header >= KERNEL_BASE && header - KERNEL_BASE < lowmem - 0x10000) {
		uint8_t *mh = gpa(header - KERNEL_BASE), *at = mh + 32;
		for (uint32_t i = 0; i < ((uint32_t *)mh)[4]; i++, at += ((uint32_t *)at)[1])
			if (((uint32_t *)at)[0] == LC_SEGMENT_64 && (strncmp((char *)at + 8, "__KLD", 16) == 0 || strncmp((char *)at + 8, "__KLDDATA", 16) == 0)) {
				kept += *(uint64_t *)(at + 32);
				*(uint64_t *)(at + 32) = 0;
			}
	}
	fprintf(stderr, "kcboot: %llu KB of the kernel's start stay in memory\n", (unsigned long long)kept / 1024);
}

/*
 * UVM_VMM_FAST_IPI=1: before each interrupt to another processor the kernel reads the APIC's command register, two exits,
 * to wait until the last one is out, unless it has an x2APIC (lapic_send_ipi). Ours is always out, so it never waits.
 */
static void
no_pending_ipi(const uint8_t *kc, size_t kc_size)
{
	uint64_t start, end, x2apic, x2apic_end;
	uint8_t *p = NULL, *place = NULL;
	int32_t offset;
	int found = 0;

	if (symbol_range(kc, kc_size, "_lapic_send_ipi", &start, &end) && start >= KERNEL_BASE && end - KERNEL_BASE <= lowmem && end - start < 0x1000)
		p = gpa(start - KERNEL_BASE);
	if (p != NULL && symbol_range(kc, kc_size, "_is_x2apic", &x2apic, &x2apic_end)) {
		/* cmpl $0, _is_x2apic(%rip), then jne past the wait or je to it */
		for (uint64_t i = 0; i + 9 <= end - start; i++) {
			memcpy(&offset, p + i + 2, 4);
			if (p[i] == 0x83 && p[i + 1] == 0x3d && p[i + 6] == 0 && start + i + 7 + (uint64_t)(int64_t)offset == x2apic &&
			    (p[i + 7] == 0x75 || p[i + 7] == 0x74)) {
				place = p + i + 7;
				found++;
			}
		}
	}
	if (found == 1 && place[0] == 0x75)
		place[0] = 0xeb;
	else if (found == 1)
		place[0] = place[1] = 0x90;
	/* Up to macOS 10.15 the kernel waits on an x2APIC too: call *8(%reg), then a test of bit 12. The call becomes xorl %eax, %eax. */
	if (found == 0 && p != NULL) {
		for (uint64_t i = 0; i + 8 <= end - start; i++)
			if (p[i] == 0xff && (p[i + 1] & 0xf8) == 0x50 && p[i + 1] != 0x54 &&
			    (memcmp(p + i + 3, "\xa9\0\x10\0\0", 5) == 0 || memcmp(p + i + 3, "\xf6\xc4\x10", 3) == 0)) {
				place = p + i;
				found++;
			}
		if (found == 1)
			memcpy(place, "\x31\xc0\x90", 3);
	}
	fprintf(stderr, "kcboot: wait before interrupts between processors found %d times, %s\n", found, found == 1 ? "taken out" : "left as it is");
}

/*
 * UVM_VMM_LAZY_TIMER=1: at each switch to a thread the kernel sets the APIC's timer to the end of the thread's 10 ms, and
 * at each switch to idle it turns the timer off: three or four exits each. Here a timer that goes off earlier than
 * needed stays as it is, and nothing turns it off. When it goes off, the kernel looks for what is due and sets it again.
 *
 * rtc_timer_lapic holds the two functions for the timer. In front of them go these two, in the unused end of the kernel's
 * text, with the time for which each processor's timer is set in the unused end of its data.
 */
extern const uint8_t lazy[] __asm__("uvm_lazy_timer"), lazy_config[] __asm__("uvm_lazy_timer_config"), lazy_end[] __asm__("uvm_lazy_timer_end");
#define LAZY_CPU_NUMBER 0x1111111111111111ull
#define LAZY_SET_FOR 0x2222222222222222ull
#define LAZY_SET 0x3333333333333333ull
#define LAZY_CONFIG 0x4444444444444444ull
#ifdef __x86_64__	/* elsewhere arm64/guest_code.py makes it */
__asm__(
"	.data\n"
"	.globl uvm_lazy_timer\n"
"	.globl uvm_lazy_timer_config\n"
"	.globl uvm_lazy_timer_end\n"
"uvm_lazy_timer:\n"		/* uint64_t set(uint64_t deadline, uint64_t now): the time it's set for; deadline 0 is off */
"	xorl	%eax, %eax\n"
"	testq	%rdi, %rdi\n"
"	je	3f\n"
"	pushq	%rdi\n"
"	pushq	%rsi\n"
"	pushq	%rbx\n"
"	movabsq	$0x1111111111111111, %rax\n"
"	callq	*%rax\n"
"	movl	%eax, %eax\n"
"	movabsq	$0x2222222222222222, %rbx\n"
"	leaq	(%rbx,%rax,8), %rbx\n"
"	movq	8(%rsp), %rsi\n"
"	movq	16(%rsp), %rdi\n"
"	movq	(%rbx), %rax\n"
"	cmpq	%rdi, %rax\n"
"	ja	1f\n"
"	leaq	1000000(%rsi), %rcx\n"	/* within 1 ms it may be about to go off, or have gone off a little early */
"	cmpq	%rcx, %rax\n"
"	ja	2f\n"
"1:	movabsq	$0x3333333333333333, %rax\n"
"	callq	*%rax\n"
"	movq	%rax, (%rbx)\n"
"2:	popq	%rbx\n"
"	popq	%rsi\n"
"	popq	%rdi\n"
"3:	retq\n"
"uvm_lazy_timer_config:\n"
"	pushq	%rbx\n"
"	movabsq	$0x1111111111111111, %rax\n"
"	callq	*%rax\n"
"	movl	%eax, %eax\n"
"	movabsq	$0x2222222222222222, %rbx\n"
"	movq	$0, (%rbx,%rax,8)\n"
"	popq	%rbx\n"
"	movabsq	$0x4444444444444444, %rax\n"
"	jmpq	*%rax\n"
"uvm_lazy_timer_end:\n"
"	.text\n"
);
#endif

static void
lazy_timer(const uint8_t *kc, size_t kc_size)
{
	const size_t size = (size_t)(lazy_end - lazy);
	uint64_t cpu_number, table, end, text = 0, data = 0, code, times, was[2], value;

	if (!symbol_range(kc, kc_size, "_cpu_number", &cpu_number, &end) || !symbol_range(kc, kc_size, "_rtc_timer_lapic", &table, &end) ||
	    table < KERNEL_BASE || table + sizeof(was) - KERNEL_BASE > lowmem || (code = text_end(kc, cpu_number, size, &text)) == 0 ||
	    (times = text_end(kc, table, VM_MAXCPU * 8, &data)) == 0) {
		fprintf(stderr, "kcboot: the timer as usual, no symbols or no room\n");
		return;
	}
	memcpy(was, gpa(table - KERNEL_BASE), sizeof(was));
	if (was[0] < text || was[0] >= code || was[1] < text || was[1] >= code) {
		fprintf(stderr, "kcboot: the timer as usual, its functions aren't where they should be\n");
		return;
	}
	uint8_t *p = gpa(code - KERNEL_BASE);
	memcpy(p, lazy, size);
	for (size_t i = 0; i + 8 <= size; i++) {
		memcpy(&value, p + i, 8);
		value = value == LAZY_CPU_NUMBER ? cpu_number : value == LAZY_SET_FOR ? times : value == LAZY_SET ? was[1] :
		    value == LAZY_CONFIG ? was[0] : 0;
		if (value != 0)
			memcpy(p + i, &value, 8);
	}
	was[0] = code + (uint64_t)(lazy_config - lazy);
	was[1] = code;
	memcpy(gpa(table - KERNEL_BASE), was, sizeof(was));
	fprintf(stderr, "kcboot: the timer is only set when it has to go off earlier\n");
}

/*
 * Apple's commpage_populate_one() publishes the address of a commpage in commPagePtr32 or commPagePtr64 and then writes to the page for the first time.
 * That write still takes a page fault, and until it's over, whatever ends a thread's time slice or switches threads on any processor writes to the page too
 * (commpage_update_mach_approximate_time), where the kernel can't take a fault: it panics. So the page gets its first write, a zero, inside
 * commpage_allocate(), before anyone knows its address. UVM_VMM_COMMPAGE=0 leaves the kernel as it is.
 *
 * That function has no symbol. It is what commpage_text_populate() calls for the value that goes to commPageTextPtr32. Its first instructions move to the
 * unused end of the kernel's text, behind the ones that call them and then write.
 *
 * UVM_VMM_COMMPAGE_TEST=MS, for tests: publishes the first page's address right there and waits MS milliseconds, as if the processor had
 * been taken away at the worst moment, and says how long the first writes took.
 */
extern const uint8_t commpage_test[] __asm__("uvm_commpage_test"), commpage_test_end[] __asm__("uvm_commpage_test_end");
#define TEST_WRITE 0x1111111111111111ull
#define TEST_TOOK 0x2222222222222222ull
#define TEST_POINTER 0x3333333333333333ull
#define TEST_WAIT 0x4444444444444444ull
#ifdef __x86_64__	/* elsewhere arm64/guest_code.py makes it */
__asm__(
"	.data\n"
"	.globl uvm_commpage_test\n"
"	.globl uvm_commpage_test_end\n"
"uvm_commpage_test:\n"
"	movq	%rax, %rsi\n"
"	movabsq	$0x1111111111111111, %rcx\n"
"	testq	%rcx, %rcx\n"
"	je	2f\n"
"	rdtsc\n"
"	movl	%eax, %edi\n"
"	movb	$0, (%rsi)\n"
"	rdtsc\n"
"	subl	%edi, %eax\n"
"	movabsq	$0x2222222222222222, %rcx\n"
"	cmpl	$1, (%rcx)\n"
"	je	1f\n"
"	addq	$4, %rcx\n"
"1:	movl	%eax, (%rcx)\n"
"2:	movabsq	$0x3333333333333333, %rcx\n"
"	cmpq	$0, (%rcx)\n"
"	jne	4f\n"
"	movq	%rsi, (%rcx)\n"
"	rdtsc\n"
"	shlq	$32, %rdx\n"
"	leaq	(%rdx,%rax), %rdi\n"
"	movabsq	$0x4444444444444444, %rcx\n"
"	addq	%rcx, %rdi\n"
"3:	pause\n"
"	rdtsc\n"
"	shlq	$32, %rdx\n"
"	orq	%rdx, %rax\n"
"	cmpq	%rdi, %rax\n"
"	jb	3b\n"
"4:	movq	%rsi, %rax\n"
"	retq\n"
"uvm_commpage_test_end:\n"
"	.text\n"
);
#endif

static void *
first_writes(void *arg)
{
	volatile uint32_t *took = arg;

	for (int i = 0; i < 120000 && (took[0] == 1 || took[1] == 1); i++)
		usleep(500);
	double us = 1e6 / (double)uvm_host_tsc_hz();
	if (took[1] != 1)
		fprintf(stderr, "kcboot: the commpages' first writes took %.1f and %.1f us\n", took[0] * us, took[1] * us);
	return NULL;
}

static void
commpage_first_write(const uint8_t *kc, size_t kc_size, bool write, const char *test)
{
	/* subq $8, %rsp; call 1f; movb $0, (%rax); nop; addq $8, %rsp; ret; 1: what the function began with; jmp to what follows it */
	uint8_t code[64] = {0x48, 0x83, 0xec, 0x08, 0xe8, 9 + 1, 0, 0, 0, 0xc6, 0x00, 0x00, 0x66, 0x90, 0x48, 0x83, 0xc4, 0x08, 0xc3};
	static const uint8_t frame[] = {0x55, 0x48, 0x89, 0xe5};
	const size_t moved = 19, test_size = test != NULL ? (size_t)(commpage_test_end - commpage_test) : 0;
	uint64_t start, end, pointer, pointer_end, text_pointer, unused, text = 0, data = 0, function = 0, room, took = 0, value;
	int32_t offset;
	size_t n = sizeof(frame), size;

	if (!symbol_range(kc, kc_size, "_commpage_text_populate", &start, &end) || !symbol_range(kc, kc_size, "_commPageTextPtr32", &text_pointer, &unused) ||
	    !symbol_range(kc, kc_size, "_commPagePtr32", &pointer, &pointer_end) || start < KERNEL_BASE || end - KERNEL_BASE > lowmem) {
		fprintf(stderr, "kcboot: no commpage symbols, its first write as usual\n");
		return;
	}
	const uint8_t *p = gpa(start - KERNEL_BASE);
	for (uint64_t i = 0; i + 32 <= end - start && i < 0x80 && function == 0; i++) {
		if (p[i] != 0xe8)
			continue;
		for (uint64_t j = i + 5; j < i + 25; j++) {
			memcpy(&offset, p + j + 3, 4);
			if ((p[j] & 0xfb) == 0x48 && p[j + 1] == 0x89 && (p[j + 2] & 0xc7) == 0x05 && start + j + 7 + (uint64_t)(int64_t)offset == text_pointer) {
				memcpy(&offset, p + i + 1, 4);
				function = start + i + 5 + (uint64_t)(int64_t)offset;
				break;
			}
		}
	}
	if (function < KERNEL_BASE || function + 32 - KERNEL_BASE > lowmem || memcmp(gpa(function - KERNEL_BASE), frame, sizeof(frame)) != 0) {
		fprintf(stderr, "kcboot: commpage_allocate not found, its first write as usual\n");
		return;
	}
	uint8_t *first = gpa(function - KERNEL_BASE);
	while (n < 5 && ((first[n] & 0xf8) == 0x50 || (first[n] == 0x41 && (first[n + 1] & 0xf8) == 0x50)))
		n += first[n] == 0x41 ? 2 : 1;
	size = moved + n + 5;
	if (n < 5 || (room = text_end(kc, function, size + test_size, &text)) == 0 ||
	    (test != NULL && (took = text_end(kc, pointer, 16, &data)) == 0)) {
		fprintf(stderr, "kcboot: no room to write to the commpage first\n");
		return;
	}
	memcpy(code + moved, first, n);
	code[moved + n] = 0xe9;
	memcpy(code + moved + n + 1, &(int32_t){ (int32_t)(function + n - (room + size)) }, 4);
	if (test != NULL) {
		uint8_t *t = gpa(room + size - KERNEL_BASE);
		memcpy(t, commpage_test, test_size);
		for (size_t i = 0; i + 8 <= test_size; i++) {
			memcpy(&value, t + i, 8);
			if (value == TEST_WRITE)
				memcpy(t + i, &(uint64_t){ write }, 8);
			else if (value == TEST_TOOK)
				memcpy(t + i, &took, 8);
			else if (value == TEST_POINTER)
				memcpy(t + i, &pointer, 8);
			else if (value == TEST_WAIT)
				memcpy(t + i, &(uint64_t){ strtoull(test, NULL, 0) * (uvm_host_tsc_hz() / 1000) }, 8);
		}
		code[9] = 0xe8;
		memcpy(code + 10, &(int32_t){ (int32_t)(size - 14) }, 4);
		((uint32_t *)gpa(took - KERNEL_BASE))[0] = ((uint32_t *)gpa(took - KERNEL_BASE))[1] = 1;
		pthread_t thread;
		if (write && pthread_create(&thread, NULL, first_writes, gpa(took - KERNEL_BASE)) == 0)
			pthread_detach(thread);
	}
	memcpy(gpa(room - KERNEL_BASE), code, size);
	first[0] = 0xe9;
	memcpy(first + 1, &(int32_t){ (int32_t)(room - (function + 5)) }, 4);
	if (write)
		fprintf(stderr, "kcboot: the commpage gets its first write before its address is known\n");
	if (test != NULL)
		fprintf(stderr, "kcboot: test: the commpage's address is known %s ms before the kernel goes on\n", test);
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

/* The rest of the segment stays as it is: the VM's memory is new, so it's zero. */
static void
load_segment(int fd, uint64_t vmaddr, uint64_t fileoff, uint64_t filesize)
{
	if (pread(fd, gpa(vmaddr - KERNEL_BASE), filesize, (off_t)fileoff) != (ssize_t)filesize) {
		fprintf(stderr, "kcboot: %s ends early\n", config.kc);
		exit(1);
	}
}

/* Most of the time goes into the host's page faults on new memory, which several threads can take at once. */
#define COPY_CHUNK (2ull << 20)
#define COPY_THREADS 4
static struct {
	int fd;
	unsigned count, next;
	struct { uint64_t vmaddr, fileoff, filesize; } segment[64];
	uint64_t chunks[65];
} copies;

static void *
copy_chunks(void *unused)
{
	uint64_t chunk;
	unsigned i = 0;

	(void)unused;
	while ((chunk = __atomic_fetch_add(&copies.next, 1, __ATOMIC_RELAXED)) < copies.chunks[copies.count]) {
		while (chunk >= copies.chunks[i + 1])
			i++;
		uint64_t at = (chunk - copies.chunks[i]) * COPY_CHUNK, left = copies.segment[i].filesize - at;
		load_segment(copies.fd, copies.segment[i].vmaddr + at, copies.segment[i].fileoff + at,
		    left < COPY_CHUNK ? left : COPY_CHUNK);
	}
	return NULL;
}

/* Whether NAME is in LIST: names with commas between them, X* for all that start with X. */
static bool
listed(const char *list, const char *name, size_t name_len)
{
	for (const char *c = list; c != NULL && *c; c += strcspn(c, ","), c += *c == ',') {
		size_t len = strcspn(c, ",");
		if (len > 1 && c[len - 1] == '*' ? name_len >= len - 1 && memcmp(c, name, len - 1) == 0
		    : name_len == len && memcmp(c, name, len) == 0)
			return true;
	}
	return false;
}

/*
 * With UVM_VMM_TRIM=1, what stays out of the kext list: keys the kernel doesn't read, the matching entries for the provider classes
 * in UVM_VMM_DROP_CLASSES, and those of the bundles in UVM_VMM_DROP_DRIVERS. The bundles themselves stay listed.
 * The drivers in UVM_VMM_EARLY_CLASSES (their IOClass) don't wait for BSD's start any more.
 * With UVM_VMM_KEXTS=FILE only the bundles in FILE stay, one to a line, and those that they need.
 */
static struct kext_choice {
	const char *classes, *drivers, *early;
	char *kexts;
	size_t count;
	struct { const char *bundle; size_t len; } gone[1024];
} choice;

static bool
kept_kext(const char *bundle, size_t len)
{
	if (listed("com.apple.kernel*,com.apple.kpi.*", bundle, len))
		return true;
	for (const char *c = choice.kexts; *c; c += strcspn(c, "\n"), c += *c == '\n')
		if (strcspn(c, "\n") == len && memcmp(c, bundle, len) == 0)
			return true;
	return false;
}

static int
may_go(void *ctx, enum kc_trim_what what, const char *bundle, size_t bundle_len, const char *name, size_t name_len)
{
	(void)ctx;
	if (what == KC_TRIM_GONE && choice.count < sizeof(choice.gone) / sizeof(choice.gone[0]) &&
	    (choice.gone[choice.count].bundle = strndup(bundle, bundle_len)) != NULL)
		choice.gone[choice.count++].len = bundle_len;
	if (what == KC_TRIM_KEXT || what == KC_TRIM_LIBRARY)
		return choice.kexts != NULL && !kept_kext(bundle, bundle_len);
	if (what == KC_TRIM_WAIT)
		return name != NULL && listed(choice.early, name, name_len);
	if (what != KC_TRIM_PERSONALITY)
		return what == KC_TRIM_KEY;
	return listed(choice.drivers, bundle, bundle_len) || (name != NULL && listed(choice.classes, name, name_len));
}

static int
is_gone(void *ctx, const char *bundle, size_t len)
{
	(void)ctx;
	for (size_t i = 0; i < choice.count; i++)
		if (choice.gone[i].len == len && memcmp(choice.gone[i].bundle, bundle, len) == 0)
			return 1;
	return 0;
}

static char *
read_text(const char *name)
{
	char *text = NULL;
	size_t room = 0;
	FILE *f = fopen(name, "r");

	if (f == NULL || getdelim(&text, &room, 0, f) <= 0) {
		fprintf(stderr, "kcboot: %s: %s\n", name, f == NULL ? strerror(errno) : "empty");
		free(text);
		text = NULL;
	}
	if (f != NULL)
		fclose(f);
	return text;
}

static void
trim_kext_list(const uint8_t *segment)
{
	uint64_t vmaddr = *(const uint64_t *)(segment + 24), vmsize = *(const uint64_t *)(segment + 32);
	uint64_t at = 0;
	for (uint32_t i = 0; i < *(const uint32_t *)(segment + 64); i++)
		if (strncmp((const char *)segment + 72 + 80 * i, "__info", 16) == 0)
			at = *(const uint64_t *)(segment + 72 + 80 * i + 32);
	choice.classes = getenv("UVM_VMM_DROP_CLASSES"), choice.drivers = getenv("UVM_VMM_DROP_DRIVERS"), choice.early = getenv("UVM_VMM_EARLY_CLASSES");
	if (getenv("UVM_VMM_KEXTS") != NULL)
		choice.kexts = read_text(getenv("UVM_VMM_KEXTS"));

	if (at < vmaddr || at >= vmaddr + vmsize)
		return;
	char *list = gpa(at - KERNEL_BASE);
	size_t room = vmaddr + vmsize - at, was = strnlen(list, room);
	double before = seconds();
	size_t now = kc_trim_prelink_info(list, room, may_go, NULL);
	if (now == was)
		choice.count = 0;
	fprintf(stderr, "kcboot: kext list %zu bytes, was %zu (%.0f ms)\n", now, was, (seconds() - before) * 1e3);
}

/*
 * UVM_VMM_NOT_LOADED=BUNDLE,...: security extensions and drivers that the kernel doesn't start by itself any more: their key in the kext list, a driver's
 * list of what it fits, gets another name of the same length. They stay in the list and can still be loaded by name.
 */
static void
not_loaded(const uint8_t *segment, const char *bundles)
{
	static const char *const keys[] = {"<key>AppleSecurityExtension</key>", "<key>IOKitPersonalities</key>"};
	uint64_t at = *(const uint64_t *)(segment + 24);

	for (uint32_t i = 0; i < *(const uint32_t *)(segment + 64); i++)
		if (strncmp((const char *)segment + 72 + 80 * i, "__info", 16) == 0)
			at = *(const uint64_t *)(segment + 72 + 80 * i + 32);
	if (at < KERNEL_BASE || at - KERNEL_BASE >= lowmem)
		return;
	char *list = gpa(at - KERNEL_BASE), *end = list + strnlen(list, *(const uint64_t *)(segment + 24) + *(const uint64_t *)(segment + 32) - at);
	for (const char *b = bundles; *b; b += strcspn(b, ","), b += *b == ',') {
		int len = (int)strcspn(b, ","), found = 0;
		char *name;
		if (len == 0 || asprintf(&name, ">%.*s</string>", len, b) < 0)
			continue;
		for (char *p = list; !found && (p = memmem(p, (size_t)(end - p), name, strlen(name))) != NULL; p++) {
			char *tag = p, *from, *to;
			while (tag > list && *tag != '<')
				tag--;
			while (tag > list && (tag[-1] == ' ' || tag[-1] == '\t' || tag[-1] == '\n'))
				tag--;
			if (tag - list < 29 || memcmp(tag - 29, "<key>CFBundleIdentifier</key>", 29) != 0)
				continue;
			int depth = 0;
			for (from = tag; from > list && depth >= 0; from--)
				depth += strncmp(from - 1, "</dict>", 7) == 0 ? 1 : strncmp(from - 1, "<dict", 5) == 0 && from[4] != '/' ? -1 : 0;
			depth = 0;
			for (to = tag; to < end && depth >= 0; to++)
				depth += strncmp(to, "</dict>", 7) == 0 ? -1 : strncmp(to, "<dict", 5) == 0 && to[5] != '/' ? 1 : 0;
			for (size_t i = 0; i < 2 && !found; i++) {
				char *k = memmem(from, (size_t)(to - from), keys[i], strlen(keys[i]));
				if (k != NULL) {
					k[5] = 'X';
					found = 1;
				}
			}
		}
		fprintf(stderr, "kcboot: %.*s %s\n", len, b, found ? "isn't loaded at the start" : "has no key to take away");
		free(name);
	}
}

uint64_t
kcboot(void)
{
	struct stat st;
	const uint8_t *kc;
	uint64_t lo = ~0ull, hi = 0, mh_vm = 0;
	uint64_t link_vm = 0, link_size = 0, link_off = 0, link_file = 0, loaded_link[3] = {0};
	bool link_out = false;
	int fd;

	lowmem = xh_vm_get_lowmem_size();
	guest = xh_vm_map_gpa(0, lowmem);
	if ((fd = open(config.kc, O_RDONLY)) < 0 || fstat(fd, &st) < 0 ||
	    (kc = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0)) == MAP_FAILED) {
		perror(config.kc);
		exit(1);
	}

	const uint32_t *mh = (const uint32_t *)kc;
	if (st.st_size < 32 || mh[0] != 0xfeedfacf || (mh[3] != MH_FILESET && mh[3] != MH_EXECUTE)) {
		bool packed = st.st_size >= 32 && (memcmp(kc, "comp", 4) == 0 || memcmp(kc, "\xca\xfe\xba\xbe", 4) == 0);
		fprintf(stderr, "kcboot: %s is not a kernel collection%s\n", config.kc,
		    packed ? ", but a packed kernel: vmm/tools/unpack-kernel.py unpacks it" : "");
		exit(1);
	}
	bool fileset = mh[3] == MH_FILESET;
	if (kernel_header(kc) != NULL)
		uvm_threads_kernel(kernel_header(kc), kc, (size_t)st.st_size);
	const uint8_t *lc = kc + 32, *kext_list = NULL, *prelink = NULL;
	pthread_t copier[COPY_THREADS];
	const char *trim = getenv("UVM_VMM_TRIM"), *linkedit = getenv("UVM_VMM_LINKEDIT");
	bool drop_linkedit = linkedit != NULL && *linkedit == '0' && strstr(config.cmdline, "keepsyms=1") == NULL;
	char *line;
	/* Up to macOS 10.15 the kernel copies __LINKEDIT out and back at the end of its start, unless it is told to keep it where it is. */
	if (drop_linkedit && !fileset && asprintf(&line, "%s keepsyms=1", config.cmdline) > 0) {
		config.cmdline = line;
		drop_linkedit = false;
	}
	const char *ready = getenv("UVM_VMM_READY");
	char *key = ready != NULL && *ready != '\0' ? ready_key(&st, drop_linkedit) : NULL, ready_file[PATH_MAX];
	if (key == NULL || !ready_path(ready, config.kc, key, ready_file, sizeof(ready_file)))
		ready = NULL;
	else
		ready = ready_file;
	struct ready kept = {0};
	if (ready != NULL && ready_map(ready, key, guest, lowmem, &kept)) {
		fprintf(stderr, "kcboot: the kernel is ready from an earlier start\n");
		lo = KERNEL_BASE + kept.gpa;
		hi = lo + kept.size;
		mh_vm = kept.header;
		if (kept.cache_check != 0)
			cache_check = (volatile uint32_t *)(guest + kept.cache_check);
		if (kept.commands_first)
			commands_first();
		goto prepared;
	}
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
				if (drop_linkedit && strncmp((const char *)lc + 8, "__LINKEDIT", 16) == 0) {
					link_vm = vmaddr, link_size = vmsize, link_off = fileoff, link_file = filesize;
					lc += size;
					continue;
				}
				if (strncmp((const char *)lc + 8, "__LINKEDIT", 16) == 0)
					loaded_link[0] = vmaddr, loaded_link[1] = fileoff, loaded_link[2] = filesize;
				if (strncmp((const char *)lc + 8, "__PRELINK_INFO", 16) == 0)
					prelink = lc;
				if (strncmp((const char *)lc + 8, "__PRELINK_INFO", 16) == 0 && trim != NULL && *trim == '1')
					kext_list = lc;
				else if (copies.count < 64) {
					copies.segment[copies.count].vmaddr = vmaddr;
					copies.segment[copies.count].fileoff = fileoff;
					copies.segment[copies.count].filesize = filesize;
					copies.chunks[copies.count + 1] = copies.chunks[copies.count] + (filesize + COPY_CHUNK - 1) / COPY_CHUNK;
					copies.count++;
				} else
					load_segment(fd, vmaddr, fileoff, filesize);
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
	copies.fd = fd;
	for (int i = 0; i < COPY_THREADS; i++)
		if (pthread_create(&copier[i], NULL, copy_chunks, NULL) != 0)
			copier[i] = 0;
	if (kext_list != NULL) {
		load_segment(fd, *(const uint64_t *)(kext_list + 24), *(const uint64_t *)(kext_list + 40),
		    *(const uint64_t *)(kext_list + 48));
		trim_kext_list(kext_list);
	}
	copy_chunks(NULL);
	for (int i = 0; i < COPY_THREADS; i++)
		if (copier[i] != 0)
			pthread_join(copier[i], NULL);
	if (prelink != NULL && getenv("UVM_VMM_NOT_LOADED") != NULL)
		not_loaded(prelink, getenv("UVM_VMM_NOT_LOADED"));
	/* UVM_VMM_LINKEDIT=0 leaves __LINKEDIT out, so the kernel has nothing to free there. */
	if (link_size != 0) {
		const char *why = "as usual";
		double before = seconds();
		if (link_vm < hi || kc_drop_linkedit(guest, lowmem, kc, (size_t)st.st_size, mh_vm - KERNEL_BASE, &why) != 0) {
			load_segment(fd, link_vm, link_off, link_file);
			lo = link_vm < lo ? link_vm : lo;
			hi = link_vm + link_size > hi ? link_vm + link_size : hi;
			loaded_link[0] = link_vm, loaded_link[1] = link_off, loaded_link[2] = link_file;
			fprintf(stderr, "kcboot: __LINKEDIT is in memory: %s\n", why);
		} else {
			link_out = true;
			fprintf(stderr, "kcboot: no __LINKEDIT in memory (%.0f ms)\n", (seconds() - before) * 1e3);
		}
	}
	if (choice.count != 0) {
		const char *why = "";
		double before = seconds();
		int out = kc_leave_out(guest, lowmem, mh_vm - KERNEL_BASE, link_out ? 0 : loaded_link[0] - KERNEL_BASE, loaded_link[1], loaded_link[2], is_gone, NULL, &why);
		if (out < 0)
			fprintf(stderr, "kcboot: every kext stays: %s\n", why);
		else
			fprintf(stderr, "kcboot: %d kexts left out (%.0f ms)\n", out, (seconds() - before) * 1e3);
	}
	uvm_mark("kernel collection copied");
	/* Guest memory is newly mapped for each start, and nothing below writes to a type 7 range of the memory map. */
	const char *fresh = getenv("UVM_VMM_FRESH_MEMORY");
	if (fresh != NULL && *fresh == '1')
		skip_zeroing(kc, (size_t)st.st_size);
	if (getenv("UVM_VMM_FRESH_TABLES") != NULL && *getenv("UVM_VMM_FRESH_TABLES") == '1')
		skip_zeroing_tables(kc, (size_t)st.st_size);
	if (weakens("UVM_VMM_KEEP_KLD"))
		keep_bootstrap(kc);
	if (getenv("UVM_VMM_FRESH_PANIC") != NULL && *getenv("UVM_VMM_FRESH_PANIC") == '1')
		skip_zeroing_panic(kc, (size_t)st.st_size);
	if (getenv("UVM_VMM_WHOLE_NEST") != NULL && *getenv("UVM_VMM_WHOLE_NEST") == '1')
		whole_nest(kc, (size_t)st.st_size);
	if (getenv("UVM_VMM_CLOCK_LATER") != NULL && *getenv("UVM_VMM_CLOCK_LATER") == '1')
		kept.clock_later = clock_later(kc, (size_t)st.st_size);
	uint32_t later = getenv("UVM_VMM_PAGES_LATER") != NULL ? (uint32_t)atoi(getenv("UVM_VMM_PAGES_LATER")) : 0;
	uint32_t priority = getenv("UVM_VMM_PAGES_PRIORITY") != NULL ? (uint32_t)atoi(getenv("UVM_VMM_PAGES_PRIORITY")) : 0;
	/* The memory set up later counts as wired meanwhile, and process 1 raises the limit for locked memory to make up for it. */
	if ((later > 0 || priority > 0) && !secure())
		free_pages_later(kc, (size_t)st.st_size, later, priority);

	if (getenv("UVM_VMM_PAGE_CHUNK") != NULL && *getenv("UVM_VMM_PAGE_CHUNK") == '1')
		small_page_chunks(kc, (size_t)st.st_size);

	if (getenv("UVM_VMM_FAST_IPI") != NULL && *getenv("UVM_VMM_FAST_IPI") == '1')
		no_pending_ipi(kc, (size_t)st.st_size);
	const char *commpage = getenv("UVM_VMM_COMMPAGE"), *held = getenv("UVM_VMM_COMMPAGE_TEST");
	if (commpage == NULL || *commpage != '0' || held != NULL)
		commpage_first_write(kc, (size_t)st.st_size, commpage == NULL || *commpage != '0', held);
	if (getenv("UVM_VMM_LAZY_TIMER") != NULL && *getenv("UVM_VMM_LAZY_TIMER") == '1')
		lazy_timer(kc, (size_t)st.st_size);
	bool parts = getenv("UVM_VMM_CACHE_LATER") != NULL && atoi(getenv("UVM_VMM_CACHE_LATER")) != 0;
	if (parts)
		cache_check_off(kc, (size_t)st.st_size);
	if (parts && pages_before_their_hash(kc, (size_t)st.st_size)) {
		kept.commands_first = 1;
		commands_first();
	}
	const char *addresses = getenv("UVM_VMM_FIXED_ADDRESSES");
	if (weakens("UVM_VMM_FIXED_ADDRESSES") || (addresses != NULL && !secure() && (strcmp(addresses, "start") == 0 || strncmp(addresses, "0x", 2) == 0)))
		program_addresses(kc, (size_t)st.st_size, addresses);
	if (getenv("UVM_VMM_GROUPS_WAIT") == NULL || *getenv("UVM_VMM_GROUPS_WAIT") != '1')
		no_wait_for_groups(kc, (size_t)st.st_size);
	if (left_out("UVM_VMM_DTRACE"))
		no_static_probes(kc, (size_t)st.st_size);
	if (left_out("UVM_VMM_PAGE_CHECKS"))
		no_page_checks(kc, (size_t)st.st_size);
	if (getenv("UVM_VMM_SET") != NULL)
		set_variables(kc, (size_t)st.st_size, getenv("UVM_VMM_SET"));

	if (ready != NULL) {
		kept.gpa = (lo - KERNEL_BASE) & ~(PAGE - 1);
		kept.size = ((hi - KERNEL_BASE + PAGE - 1) & ~(PAGE - 1)) - kept.gpa;
		kept.header = mh_vm;
		kept.cache_check = cache_check != NULL ? (uint64_t)((const volatile uint8_t *)cache_check - guest) : 0;
		ready_save(ready, key, guest, &kept);
	}
prepared:
	free(key);
	darwin = kernel_version(kc, (size_t)st.st_size), kcboot_clock_by_ratio = darwin != 0 && darwin < 12;
	if (kept.clock_later)
		tell_the_time();
	uvm_mark("kernel prepared");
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
	/* UVM_VMM_NVRAM=NAME=VALUE: one variable of Apple's in it */
	if (getenv("UVM_VMM_NVRAM") != NULL) {
		if (nvram_put((uint8_t *)gpa(rtcode_pa) + 0x100, PAGE - 0x100, getenv("UVM_VMM_NVRAM"))) {
			rts[3 + 6] = stub_va + 0x100 + NVRAM_GET;
			rts[3 + 7] = stub_va + 0x100 + NVRAM_NEXT;
		} else
			fprintf(stderr, "uvm-vmm: UVM_VMM_NVRAM is not NAME=VALUE, or too long\n");
	}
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
	/* media=UUID names the partition itself: the root of an HFS+ disk, which has no volume group to look for. */
	if (strncmp(config.uuid, "media=", 6) == 0) {
		char matching[256];
		snprintf(matching, sizeof(matching), "<dict><key>IOProviderClass</key><string>IOMedia</string>"
		    "<key>UUID</key><string>%s</string></dict>", config.uuid + 6);
		dt_str(&t, chosen, "root-matching", matching);
	} else {
		dt_str(&t, chosen, "boot-uuid", config.uuid);
		dt_str(&t, chosen, "apfs-preboot-uuid", config.uuid);
	}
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
	const char *defaults = getenv("UVM_VMM_DEFAULTS");
	if (defaults != NULL)
		dt_defaults(&t, dt_child(&t, root, "defaults"), defaults);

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
	ba->Revision = fileset;
	ba->Version = 2;
	ba->efiMode = 64;
	const char *bf = getenv("UVM_VMM_BOOT_FLAGS");
	ba->flags = bf != NULL ? (uint16_t)strtoul(bf, NULL, 0) : 0x49;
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
	/* UVM_VMM_CSR: System Integrity Protection's flags; 0xfef turns it off, so that a changed system volume and our process 1 run. SECURE's 0x2
	 * leaves all of it on but the protection of system files, without which AMFI refuses our process 1, signed ad hoc (session 110). */
	ba->csrActiveConfig = getenv("UVM_VMM_CSR") != NULL && *getenv("UVM_VMM_CSR") != '\0' ? (uint32_t)strtoul(getenv("UVM_VMM_CSR"), NULL, 0) : secure() ? 0x2 :
	    weakens("UVM_VMM_FIXED_ADDRESSES") ? 0xfff : 0xfef;
	ba->Video.v_display = 2;
	uint64_t screen;
	uint32_t width, height;
	if (fbuf_screen(&screen, &width, &height)) {
		ba->Video.v_display = 1;
		ba->Video.v_rowBytes = width * 4, ba->Video.v_width = width, ba->Video.v_height = height, ba->Video.v_depth = 32;
		ba->Video.v_baseAddr = screen;
		uint32_t before_10_11[] = { (uint32_t)screen, 1, width * 4, width, height, 32 };
		memcpy(ba->VideoV1, before_10_11, sizeof(before_10_11));
	}
	ba->KC_hdrs_vaddr = fileset ? mh_vm : 0;

	if (darwin != 0 && darwin < 11) {
		struct boot_args_1 old = {
			.Revision = 6, .Version = 1, .efiMode = ba->efiMode, .deviceTreeP = ba->deviceTreeP, .deviceTreeLength = ba->deviceTreeLength,
			.MemoryMap = ba->MemoryMap, .MemoryMapSize = ba->MemoryMapSize, .MemoryMapDescriptorSize = ba->MemoryMapDescriptorSize, .MemoryMapDescriptorVersion = 1,
			.kaddr = ba->kaddr, .ksize = ba->ksize, .efiSystemTable = ba->efiSystemTable, .efiRuntimeServicesPageStart = ba->efiRuntimeServicesPageStart,
			.efiRuntimeServicesPageCount = ba->efiRuntimeServicesPageCount, .efiRuntimeServicesVirtualPageStart = ba->efiRuntimeServicesVirtualPageStart,
		};
		memcpy(old.CommandLine, ba->CommandLine, sizeof(old.CommandLine));
		memcpy(old.Video, ba->VideoV1, sizeof(old.Video));
		memset(ba, 0, sizeof(*ba));
		memcpy(ba, &old, sizeof(old));
	}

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
