#include "tk.h"

/* What uvm-vmm's direct boot (-f kcboot, vmm/hv/src/lib/firmware/kcboot.c) leaves for a kernel, read the way XNU does. */

#define KERNEL_BASE 0xffffff8000000000ull
#define PAGE 4096u
#define EFI_ERROR(n) (1ull << 63 | (n))
#define EFIAPI __attribute__((ms_abi))
#define DIRECT_BOOT_ONLY SKIP_IF(!direct_boot, "not started directly")

struct memory_range {
	uint32_t type, pad;
	uint64_t phys, virt, pages, attributes;
};

struct table_header {
	uint64_t signature;
	uint32_t revision, size, crc, reserved;
};

struct system_table {
	struct table_header header;
	uint64_t vendor;
	uint32_t vendor_revision, pad;
	uint64_t console[6], runtime, boot, tables;
	uint64_t table;
};

struct configuration { uint32_t guid[4]; uint64_t table; };

struct property { const char *name; uint32_t length; const uint8_t *value; };

static const struct direct_boot_args *args(void) { return (void *)(uintptr_t)boot_magic; }
static const struct memory_range *ranges(void) { return (void *)(uintptr_t)args()->memory_map; }
static unsigned range_count(void) { return args()->memory_map_size / args()->memory_map_descriptor_size; }

static const struct memory_range *range_of(uint64_t phys)
{
	for (unsigned i = 0; i < range_count(); i++)
		if (phys >= ranges()[i].phys && phys < ranges()[i].phys + ranges()[i].pages * PAGE)
			return &ranges()[i];
	return NULL;
}

static bool in_type(uint64_t phys, uint64_t size, uint32_t type)
{
	const struct memory_range *r = range_of(phys);
	return r && r->type == type && phys + size <= r->phys + r->pages * PAGE;
}

/* The kernel's own view of low memory, which the hand-over's virtual addresses use. */
static void map_kernel_base(void)
{
	pml4[511] = (uintptr_t)pdpt + 3;
	write_cr3(read_cr3());
}

/* Memory above 4 GB, 2 MB at a time. */
static const uint64_t *high_window(uint64_t phys)
{
	static uint64_t middle[512] __attribute__((aligned(4096))), low[512] __attribute__((aligned(4096)));
	const uintptr_t window = 1ull << 39;
	middle[0] = (uintptr_t)low + 3;
	low[0] = (phys & ~0x1fffffull) + 0x83;
	pml4[1] = (uintptr_t)middle + 3;
	write_cr3(read_cr3());
	return (void *)(window + (phys & 0x1fffff));
}

static uint32_t crc32(const uint8_t *p, size_t n, size_t zero_at)
{
	uint32_t c = ~0u;
	for (size_t i = 0; i < n; i++) {
		c ^= i >= zero_at && i < zero_at + 4 ? 0 : p[i];
		for (int k = 0; k < 8; k++)
			c = c >> 1 ^ (0xedb88320u & -(c & 1));
	}
	return ~c;
}

static bool header_good(const struct table_header *h, uint64_t signature, uint32_t size)
{
	return h->signature == signature && h->size == size && h->crc == crc32((const void *)h, size, 16);
}

static uint8_t sum(const uint8_t *p, unsigned n)
{
	uint8_t s = 0;
	while (n--)
		s = (uint8_t)(s + *p++);
	return s;
}

/* Walks a node: finds the child or property that PATH names, or with no path checks the whole tree. NULL: broken. */
static const uint32_t *walk(const uint32_t *node, const uint32_t *end, const char *path, struct property *found, int depth)
{
	if (depth > 8 || node + 2 > end)
		return NULL;
	uint32_t properties = node[0], children = node[1];
	const uint32_t *p = node + 2;
	size_t part = 0;
	while (path && path[part] && path[part] != '/')
		part++;
	bool leaf = path && !path[part];
	for (; properties; properties--) {
		if (p + 9 > end)
			return NULL;
		const char *name = (const char *)p;
		uint32_t length = p[8] & 0x7fffffff;
		if (name[31] || length > (uint32_t)((uintptr_t)end - (uintptr_t)(p + 9)))
			return NULL;
		if (leaf && strlen(name) == part && !memcmp(name, path, part))
			*found = (struct property){ name, length, (const uint8_t *)(p + 9) };
		p += 9 + (length + 3) / 4;
	}
	for (; children; children--) {
		struct property own = { 0 };
		const uint32_t *next = walk(p, end, "name", &own, depth + 1);
		if (!next || !own.name || !own.length || own.value[own.length - 1])
			return NULL;
		if (path && !leaf && strlen((const char *)own.value) == part && !memcmp(own.value, path, part))
			walk(p, end, path + part + 1, found, depth + 1);
		p = next;
	}
	return p;
}

static struct property property(const char *path)
{
	struct property found = { 0 };
	const uint32_t *tree = (void *)(uintptr_t)args()->device_tree;
	walk(tree, tree + args()->device_tree_length / 4, path, &found, 0);
	return found;
}

static bool is_text(const char *path, const char *text)
{
	struct property p = property(path);
	return p.name && p.length == strlen(text) + 1 && !memcmp(p.value, text, p.length);
}

static bool is_number(const char *path, uint64_t value, uint32_t size)
{
	struct property p = property(path);
	return p.name && p.length == size && !memcmp(p.value, &value, size);
}

static int hex(char c)
{
	return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}

/* Runs first: later checks write to low memory. */
CHECK(00, handover_fresh, "handover-fresh-memory")
{
	DIRECT_BOOT_ONLY;
	REQUIRE(is_number("chosen/uvm-fresh-memory", 1, 4), "the device tree does not promise it");
	uint64_t total = 0;
	for (unsigned i = 0; i < range_count(); i++) {
		const struct memory_range *r = &ranges()[i];
		if (r->type != 7)
			continue;
		for (uint64_t at = r->phys, end = r->phys + r->pages * PAGE; at < end; ) {
			uint64_t stop = (at | 0x1fffff) + 1;
			if (stop > end)
				stop = end;
			const uint64_t *p = at < 1ull << 32 ? (void *)at : high_window(at);
			uint64_t bits = 0;
			for (size_t n = 0; n < (stop - at) / 8; n += 4)
				bits |= p[n] | p[n + 1] | p[n + 2] | p[n + 3];
			if (bits)
				for (size_t n = 0; n < (stop - at) / 8; n++)
					REQUIRE(!p[n], "%lx holds %lx", at + n * 8, p[n]);
			total += stop - at;
			at = stop;
		}
	}
	note("%lu MB, all zero", total >> 20);
	return OK;
}

CHECK(01, handover_args, "handover-boot-args")
{
	DIRECT_BOOT_ONLY;
	const struct direct_boot_args *a = args();
	REQUIRE(a->revision == 1 && a->version == 2 && a->efi_mode == 64, "revision %u version %u EFI %u",
	    a->revision, a->version, a->efi_mode);
	REQUIRE((boot_cr0 | 0x10) == 0x31 && !(boot_eflags & 0x200), "entered with cr0 %x, eflags %x", boot_cr0, boot_eflags);
	REQUIRE(a->memory_map_descriptor_size == sizeof(struct memory_range) && a->memory_map_descriptor_version == 1,
	    "memory map descriptors of %u bytes", a->memory_map_descriptor_size);
	uint64_t memory = (mem_upper_kb + 1024ull) * 1024 + high_memory_size;
	char wanted[16];
	if (option("megabytes", wanted, sizeof(wanted))) {
		memory = 0;
		for (const char *c = wanted; *c; c++)
			memory = memory * 10 + (uint64_t)(*c - '0');
		memory <<= 20;
	}
	REQUIRE(a->physical_memory_size == memory, "%lu bytes of memory, not %lu", a->physical_memory_size, memory);
	uint64_t start = a->kaddr, end = start + a->ksize;
	REQUIRE(start == 0x100000 && end >= (uintptr_t)image_end && !(end & (PAGE - 1)), "kernel at %lx to %lx", start, end);
	REQUIRE(boot_magic >= start && boot_magic + PAGE <= end && a->device_tree >= start &&
	    a->device_tree + a->device_tree_length <= end && a->memory_map >= start &&
	    a->memory_map + a->memory_map_size <= end && a->system_table >= start && a->system_table < end,
	    "something lies outside %lx to %lx, which XNU keeps", start, end);
	REQUIRE(a->boot_mem_start == 0 && a->kslide == 0, "slide %x", a->kslide);
	map_kernel_base();
	const uint32_t *header = (void *)a->kc_headers;
	REQUIRE(a->kc_headers >= KERNEL_BASE && header[0] == 0xfeedfacf && header[3] == 12, "no collection at %lx", a->kc_headers);
	REQUIRE(a->fsb_frequency && a->pci_config_base == 0xe0000000 && a->pci_config_last_bus == 255, "bus %lu Hz, PCI %lx",
	    a->fsb_frequency, a->pci_config_base);
	return OK;
}

CHECK(01, handover_map, "handover-memory-map")
{
	DIRECT_BOOT_ONLY;
	const struct direct_boot_args *a = args();
	const struct memory_range *r = ranges();
	uint64_t runtime = 0, usable = 0;
	for (unsigned i = 0; i < range_count(); i++) {
		REQUIRE(!((r[i].phys | r[i].virt) & (PAGE - 1)) && r[i].pages, "range %u: %lx, %lu pages", i, r[i].phys, r[i].pages);
		if (i) {
			uint64_t before = r[i - 1].phys + r[i - 1].pages * PAGE;
			REQUIRE(r[i].phys == before || (r[i].phys > before && r[i].phys == 1ull << 32),
			    "range %u starts at %lx, the one before ends at %lx", i, r[i].phys, before);
		}
		if (r[i].attributes >> 63) {
			REQUIRE(r[i].virt == (KERNEL_BASE | r[i].phys) && (r[i].type == 5 || r[i].type == 6), "range %u at %lx", i, r[i].virt);
			REQUIRE(r[i].phys >= (uint64_t)a->runtime_page * PAGE &&
			    r[i].phys + r[i].pages * PAGE <= ((uint64_t)a->runtime_page + a->runtime_pages) * PAGE,
			    "runtime range %u outside boot_args' pages", i);
			runtime += r[i].pages;
		} else
			REQUIRE(r[i].type != 5 && r[i].type != 6, "range %u is type %u, without the runtime attribute", i, r[i].type);
		if (r[i].type == 7 || r[i].type == 2)
			usable += r[i].pages * PAGE;
	}
	REQUIRE(r[0].phys == 0, "starts at %lx", r[0].phys);
	REQUIRE(runtime == a->runtime_pages && a->runtime_virtual_page == (KERNEL_BASE >> 12 | a->runtime_page), "%lu runtime pages, boot_args has %u",
	    runtime, a->runtime_pages);
	REQUIRE(usable + runtime * PAGE + 0x60000 == a->physical_memory_size, "%lu usable bytes of %lu", usable, a->physical_memory_size);
	REQUIRE(in_type(a->kaddr, (uintptr_t)image_end - a->kaddr, 2) && in_type(boot_magic, PAGE, 2) &&
	    in_type(a->device_tree, a->device_tree_length, 2) && in_type(a->memory_map, a->memory_map_size, 2),
	    "the kernel or its arguments lie in memory marked free");
	note("%u ranges, %lu MB usable", range_count(), usable >> 20);
	return OK;
}

CHECK(01, handover_tree, "handover-device-tree")
{
	DIRECT_BOOT_ONLY;
	const struct direct_boot_args *a = args();
	const uint32_t *tree = (void *)(uintptr_t)a->device_tree, *end = tree + a->device_tree_length / 4;
	REQUIRE(!(a->device_tree_length & 3) && walk(tree, end, NULL, NULL, 0) == end, "%u bytes, broken", a->device_tree_length);
	static const char *const texts[][2] = {
		{ "name", "/" }, { "compatible", "ACPI" }, { "efi/firmware-abi", "EFI64" }, { "chosen/booter-name", "uvm-vmm" },
		{ "efi/platform/board-id", "Mac-AA95B1DDAB278B95" },
	};
	for (unsigned i = 0; i < sizeof(texts) / sizeof(*texts); i++)
		REQUIRE(is_text(texts[i][0], texts[i][1]), "%s is not %s", texts[i][0], texts[i][1]);
	REQUIRE(is_text("chosen/boot-args", a->command_line), "boot-args differs from the command line");
	char uuid[40];
	if (option("uuid", uuid, sizeof(uuid)))
		REQUIRE(is_text("chosen/boot-uuid", uuid) && is_text("chosen/apfs-preboot-uuid", uuid), "boot-uuid is not %s", uuid);
	REQUIRE(is_number("efi/kernel-compatibility/x86_64", 1, 4) && is_number("efi/platform/FSBFrequency", a->fsb_frequency, 8) &&
	    is_number("efi/runtime-services/table", ((const struct system_table *)(uintptr_t)a->system_table)->runtime & ~KERNEL_BASE, 8),
	    "EFI properties differ from boot_args");
	struct property seed = property("chosen/random-seed");
	REQUIRE(seed.name && seed.length == 64, "no random seed of 64 bytes");
	unsigned different = 0;
	for (unsigned i = 1; i < 64; i++)
		different += seed.value[i] != seed.value[i - 1];
	REQUIRE(different > 32, "the random seed is not random");
	note("%u bytes, seed %x", a->device_tree_length, *(const uint32_t *)seed.value);
	return OK;
}

/* Apple's kernel waits for ever for the machine's ID, which it makes from this. */
CHECK(01, handover_system_id, "handover-system-id")
{
	DIRECT_BOOT_ONLY;
	struct property id = property("efi/platform/system-id");
	REQUIRE(id.name && id.length == 16, "no system-id of 16 bytes");
	uint32_t w[4];
	memcpy(w, id.value, 16);
	REQUIRE(w[0] | w[1] | w[2] | w[3], "system-id is zero");
	char wanted[40];
	if (option("system-id", wanted, sizeof(wanted)))
		for (unsigned i = 0; i < 16; i++)
			REQUIRE(id.value[i] == hex(wanted[2 * i]) * 16 + hex(wanted[2 * i + 1]), "byte %u is %x", i, id.value[i]);
	note("%x %x %x %x", w[0], w[1], w[2], w[3]);
	return OK;
}

CHECK(01, handover_ramdisk, "handover-ramdisk")
{
	DIRECT_BOOT_ONLY;
	struct property p = property("chosen/memory-map/RAMDisk");
	char size[16];
	if (!option("ramdisk", size, sizeof(size))) {
		REQUIRE(!p.name, "a disk that nobody asked for");
		note("none");
		return OK;
	}
	uint64_t wanted = 0, disk[2];
	for (const char *c = size; *c; c++)
		wanted = wanted * 10 + (uint64_t)(*c - '0');
	REQUIRE(p.name && p.length == 16, "no RAMDisk property");
	memcpy(disk, p.value, 16);
	REQUIRE(!(disk[0] & (PAGE - 1)) && disk[1] == ((wanted + PAGE - 1) & ~(PAGE - 1ull)) && in_type(disk[0], disk[1], 2),
	    "%lu bytes at %lx", disk[1], disk[0]);
	const uint8_t *data = (void *)disk[0];
	for (uint64_t i = 0; i < disk[1]; i++)
		REQUIRE(data[i] == (i < wanted ? (uint8_t)"uvm\n"[i & 3] : 0), "byte %lu is %x", i, data[i]);
	note("%lu bytes at %lx", wanted, disk[0]);
	return OK;
}

static uint64_t number(const uint8_t *p, unsigned bytes)
{
	uint64_t n = 0;
	memcpy(&n, p, bytes);
	return n;
}

/* The memory array (type 16), its devices (17) and where they are mapped (19) agree with each other and with the memory there is. */
static int memory_told(const uint8_t *entry)
{
	const uint8_t *t = (void *)number(entry + 24, 4), *end = t + number(entry + 22, 2);
	uint64_t memory = args()->physical_memory_size, array = ~0ull, all = 0, devices = 0, mapped = 0;
	unsigned count = 0;
	while (t < end) {
		uint16_t belongs = 0;
		if (t[0] == 16)
			array = number(t + 2, 2), all = number(t + 15, 8);
		if (t[0] == 17) {
			uint64_t size = number(t + 12, 2);
			belongs = (uint16_t)number(t + 4, 2), devices += (size == 0x7fff ? number(t + 28, 4) : size) << 20;
		}
		if (t[0] == 19) {
			uint64_t first = number(t + 15, 8), last = number(t + 23, 8);
			belongs = (uint16_t)number(t + 12, 2), mapped += last + 1 - first;
			REQUIRE(!(first & (PAGE - 1)) && !((last + 1) & (PAGE - 1)) && last > first, "memory from %lx to %lx", first, last);
		}
		REQUIRE((t[0] != 17 && t[0] != 19) || belongs == array, "type %u belongs to %x, the memory array is %lx", t[0], belongs, array);
		for (t += t[1]; t[0] || t[1]; t++)
			;
		t += 2, count++;
	}
	REQUIRE(t == end && count == number(entry + 28, 2), "%u tables, %lu promised", count, number(entry + 28, 2));
	REQUIRE(all == memory && devices == memory && mapped == memory, "of %lu bytes, the array has %lu, devices %lu, mapped %lu", memory, all, devices, mapped);
	return OK;
}

CHECK(01, handover_tables, "handover-efi-tables")
{
	DIRECT_BOOT_ONLY;
	map_kernel_base();
	const struct system_table *st = (void *)(uintptr_t)args()->system_table;
	REQUIRE(header_good(&st->header, 0x5453595320494249ull, sizeof(*st)), "bad system table");
	REQUIRE(header_good((void *)st->runtime, 0x56524553544e5552ull, 24 + 14 * 8), "bad runtime services table");
	const uint16_t *vendor = (void *)st->vendor;
	REQUIRE(vendor[0] == 'u' && vendor[1] == 'v' && vendor[2] == 'm' && !vendor[3], "bad vendor");
	const struct configuration *c = (void *)st->table;
	unsigned acpi = 0, smbios = 0;
	const uint8_t *smbios_table = 0;
	for (uint64_t i = 0; i < st->tables; i++) {
		const uint8_t *t = (void *)c[i].table;
		REQUIRE(range_of(c[i].table) && range_of(c[i].table)->type == 0, "table %lu at %lx, in memory marked free", i, c[i].table);
		if (c[i].guid[0] == 0x8868e871)
			acpi += !memcmp(t, "RSD PTR ", 8) && !sum(t, 20) && t[15] >= 2 && !sum(t, 36);
		if (c[i].guid[0] == 0xeb9d2d31)
			smbios += !memcmp(t, "_SM_", 4) && !sum(t, t[5]) && !memcmp(t + 16, "_DMI_", 5) && !sum(t + 16, 15), smbios_table = t;
	}
	REQUIRE(acpi == 1 && smbios == 1, "%u good ACPI and %u good SMBIOS tables of %lu", acpi, smbios, st->tables);
	return memory_told(smbios_table);
}

/* An empty settings store: Apple's kernel publishes its options from it, and waits for them. */
CHECK(01, handover_nvram, "handover-nvram")
{
	DIRECT_BOOT_ONLY;
	map_kernel_base();
	const uint64_t *service = (const uint64_t *)(((const struct system_table *)(uintptr_t)args()->system_table)->runtime + 24);
	EFIAPI uint64_t (*get_time)(void *, void *) = (void *)service[0];
	EFIAPI uint64_t (*get)(const uint16_t *, const void *, uint32_t *, uint64_t *, void *) = (void *)service[6];
	EFIAPI uint64_t (*next)(uint64_t *, uint16_t *, void *) = (void *)service[7];
	EFIAPI uint64_t (*set)(const uint16_t *, const void *, uint32_t, uint64_t, const void *) = (void *)service[8];
	EFIAPI uint64_t (*info)(uint32_t, uint64_t *, uint64_t *, uint64_t *) = (void *)service[13];
	static const uint16_t name[] = { 'b', 'o', 'o', 't', '-', 'a', 'r', 'g', 's', 0 };
	static const uint32_t apple[4] = { 0x7c436110, 0x4bba11aa, 0x65cfbea8, 0x82be6df7 };
	uint16_t found[64] = { 0 };
	uint32_t guid[4] = { 0 }, attributes = 0;
	uint8_t data[64];
	uint64_t size = sizeof(data), storage = 0, left = 0, largest = 0, r;

	REQUIRE((r = get(name, apple, &attributes, &size, data)) == EFI_ERROR(14), "GetVariable: %lx", r);
	size = sizeof(found);
	REQUIRE((r = next(&size, found, guid)) == EFI_ERROR(14), "GetNextVariableName: %lx", r);
	REQUIRE((r = set(name, apple, 7, 3, "-v")) == 0, "SetVariable: %lx", r);
	REQUIRE((r = info(7, &storage, &left, &largest)) == 0 && storage >= left && left >= largest && largest,
	    "QueryVariableInfo: %lx, %lu, %lu, %lu", r, storage, left, largest);
	REQUIRE((r = get_time(data, NULL)) == EFI_ERROR(3), "GetTime: %lx", r);
	for (unsigned i = 0; i < 14; i++)
		REQUIRE(in_type(service[i] & ~KERNEL_BASE, 16, 5), "service %u at %lx is not runtime code", i, service[i]);
	note("%lu bytes, %lu free, %lu per variable", storage, left, largest);
	return OK;
}
