#pragma once
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define MAX_CPUS 32
#define NS_PER_MS 1000000ull

enum result { FAIL, OK, SKIP };

struct check {
	const char *name;
	enum result (*run)(void);
};

#define CHECK(order, id, title)						\
	static enum result id(void);					\
	static const struct check check_##id				\
	__attribute__((section(".checks." #order), used, aligned(16))) = { title, id }; \
	static enum result id(void)

#define REQUIRE(cond, ...)						\
	do {								\
		if (!(cond)) {						\
			note(__VA_ARGS__);				\
			return FAIL;					\
		}							\
	} while (0)

#define SKIP_IF(cond, ...)						\
	do {								\
		if (cond) {						\
			note(__VA_ARGS__);				\
			return SKIP;					\
		}							\
	} while (0)

struct frame {
	uint64_t r15, r14, r13, r12, r11, r10, r9, r8;
	uint64_t rbp, rdi, rsi, rdx, rcx, rbx, rax;
	uint64_t vector, error, rip, cs, rflags, rsp, ss;
};

enum {
	VEC_PIC = 0x20,
	VEC_TIMER = 0x40,
	VEC_GUARD = 0x41,
	VEC_IOAPIC = 0x50,
	VEC_MSI = 0x70,
	VEC_IPI = 0x80,
	VEC_IPI_HIGH = 0xc0,
	VEC_GUARD_PIT = 0xd0,
	VEC_SPURIOUS = 0xff,
};

void printf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void note(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
int vformat(char *buf, size_t size, const char *fmt, va_list ap);
void *memcpy(void *dst, const void *src, size_t n);
void *memset(void *dst, int c, size_t n);
int memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);
bool listed(const char *list, const char *name);
bool option(const char *name, char *value, size_t size);

extern uint32_t boot_magic, boot_info, boot_cr0, boot_eflags;
extern uint64_t pml4[512], pdpt[512], ap_stack;
extern uint8_t stubs[], trampoline[], trampoline_end[], image_end[];
uint64_t checkpoint(uint64_t state[8]) __attribute__((returns_twice));
void rewind(uint64_t state[8]) __attribute__((noreturn));

#define USER_DATA (8 * (4 + 2 * MAX_CPUS) + 3)
#define USER_CODE (USER_DATA + 8)

extern volatile uint32_t irqs[MAX_CPUS][256];
extern void (*volatile irq_hook[256])(struct frame *);
extern bool level_vector[256];
void interrupts_init(void);
void load_cpu_tables(unsigned cpu);
void ap_main(void);
unsigned this_cpu(void);

struct trap { bool taken; uint8_t vector; uint64_t error, cr2, rip; };
extern volatile struct trap trap;
extern volatile uint64_t trap_resume;

/* Runs one instruction that may fault; execution continues after it. */
#define TRAP(insn, ...)							\
	({								\
		trap.taken = false;					\
		asm volatile("movabs $1f, %%r11\n\t"			\
			     "mov %%r11, trap_resume(%%rip)\n\t"	\
			     insn "\n1:\tmovq $0, trap_resume(%%rip)"	\
			     __VA_ARGS__);				\
		trap.taken;						\
	})

extern uint64_t tsc_khz;
extern const char *tsc_source;
void time_init(void);
uint64_t now_ns(void);
void delay_us(uint64_t us);
uint32_t sample(uint32_t (*read)(void), uint64_t *tsc);
uint64_t tsc_to_ns(uint64_t cycles);
#define WAIT_FOR(cond, ms)						\
	({								\
		uint64_t end_ = now_ns() + (ms) * NS_PER_MS;		\
		bool ok_;						\
		while (!(ok_ = (cond)) && now_ns() < end_)		\
			asm volatile("pause");				\
		ok_ || (cond);						\
	})

struct platform {
	bool acpi, hpet, pm_timer32, tcg, tcg_cpu, kvm, bhyve;
	uint32_t pm_timer, pm1a_control, pm1a_event, reset_port;
	uint32_t ioapic, hpet_base, lapic;
	uint32_t cpus;
	uint8_t cpu_apic_id[MAX_CPUS];
	uint32_t irq_gsi[16];
	bool irq_low[16], irq_level[16];
	char hypervisor[13];
};
extern struct platform platform;
void platform_init(void);
extern uint32_t mem_upper_kb;
extern uint64_t high_memory_start, high_memory_size;

/* XNU's boot_args, up to the last field uvm-vmm's direct boot fills in. */
struct direct_boot_args {
	uint16_t revision, version;
	uint8_t efi_mode, debug_mode;
	uint16_t flags;
	char command_line[1024];
	uint32_t memory_map, memory_map_size, memory_map_descriptor_size, memory_map_descriptor_version;
	uint32_t video[6], device_tree, device_tree_length, kaddr, ksize, runtime_page, runtime_pages;
	uint64_t runtime_virtual_page;
	uint32_t system_table, kslide, performance[2], key_store[2];
	uint64_t boot_mem_start, boot_mem_size, physical_memory_size, fsb_frequency, pci_config_base;
	uint32_t pci_config_first_bus, pci_config_last_bus, csr[2], smc_limit;
	uint16_t progress_meter[2];
	uint32_t display[12];
	uint64_t frame_buffer;
	uint32_t apfs[2];
	uint64_t kc_headers;
};
_Static_assert(offsetof(struct direct_boot_args, kslide) == 1108, "boot_args layout");
_Static_assert(offsetof(struct direct_boot_args, kc_headers) == 1256, "boot_args layout");
extern bool direct_boot;
uint32_t pm_timer_read(void);

bool x2apic(void);
uint32_t lapic_read(uint32_t reg);
void lapic_write(uint32_t reg, uint32_t value);
void lapic_enable(void);
void lapic_eoi(void);
void lapic_ipi(uint32_t apic_id, uint32_t low);
uint32_t ioapic_read(uint32_t reg);
void ioapic_write(uint32_t reg, uint32_t value);
unsigned ioapic_pins(void);
void ioapic_route(unsigned pin, unsigned vector, uint32_t apic_id, bool level, bool low);
void ioapic_mask(unsigned pin);
void isa_route(unsigned irq, unsigned vector);
void isa_mask(unsigned irq);
void pic_init(void);
void pic_mask(uint16_t mask);
void timer_start(unsigned vector, bool periodic, uint32_t count);
void timer_stop(void);
void interrupts_quiet(void);
void guard_start(void);
void guard_stop(void);
void pit_set(unsigned mode, unsigned count);
void pit_stop(void);
bool sleep_until(volatile uint32_t *counter, uint32_t target, unsigned ms);

extern volatile uint32_t cpus_online;
void cpu_run(unsigned cpu, void (*fn)(void *), void *arg);
bool cpu_wait(unsigned cpu, unsigned ms);

struct pci_device {
	uint8_t bus, slot, func;
	uint16_t vendor, device, subsystem;
	uint32_t class_code;
	uint64_t bar[6];
	uint32_t bar_size[6];
	bool bar_io[6];
};
extern struct pci_device pci_devices[64];
extern unsigned pci_count;
uint32_t pci_read(const struct pci_device *d, unsigned reg, unsigned size);
void pci_write(const struct pci_device *d, unsigned reg, unsigned size, uint32_t value);
unsigned pci_capability(const struct pci_device *d, uint8_t id);
struct pci_device *pci_find(uint16_t vendor, uint16_t device);
void *map_device(uint64_t address);

void power_off(void) __attribute__((noreturn));
void look_first(void);
void look_cpu(unsigned cpu);

static inline void outb(uint16_t p, uint8_t v) { asm volatile("outb %0, %1" :: "a"(v), "Nd"(p)); }
static inline void outw(uint16_t p, uint16_t v) { asm volatile("outw %0, %1" :: "a"(v), "Nd"(p)); }
static inline void outl(uint16_t p, uint32_t v) { asm volatile("outl %0, %1" :: "a"(v), "Nd"(p)); }
static inline uint8_t inb(uint16_t p) { uint8_t v; asm volatile("inb %1, %0" : "=a"(v) : "Nd"(p)); return v; }
static inline uint16_t inw(uint16_t p) { uint16_t v; asm volatile("inw %1, %0" : "=a"(v) : "Nd"(p)); return v; }
static inline uint32_t inl(uint16_t p) { uint32_t v; asm volatile("inl %1, %0" : "=a"(v) : "Nd"(p)); return v; }

static inline uint8_t read8(uintptr_t a) { return *(volatile uint8_t *)a; }
static inline uint32_t read32(uintptr_t a) { return *(volatile uint32_t *)a; }
static inline uint64_t read64(uintptr_t a) { return *(volatile uint64_t *)a; }
static inline void write8(uintptr_t a, uint8_t v) { *(volatile uint8_t *)a = v; }
static inline void write32(uintptr_t a, uint32_t v) { *(volatile uint32_t *)a = v; }
static inline void write64(uintptr_t a, uint64_t v) { *(volatile uint64_t *)a = v; }

static inline uint64_t rdmsr(uint32_t msr)
{
	uint32_t lo, hi;
	asm volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(msr));
	return (uint64_t)hi << 32 | lo;
}
static inline void wrmsr(uint32_t msr, uint64_t v)
{
	asm volatile("wrmsr" :: "c"(msr), "a"((uint32_t)v), "d"((uint32_t)(v >> 32)));
}
static inline uint64_t rdtsc(void)
{
	uint32_t lo, hi;
	asm volatile("lfence; rdtsc" : "=a"(lo), "=d"(hi));
	return (uint64_t)hi << 32 | lo;
}
static inline void cpuid(uint32_t leaf, uint32_t sub, uint32_t r[4])
{
	asm volatile("cpuid" : "=a"(r[0]), "=b"(r[1]), "=c"(r[2]), "=d"(r[3]) : "a"(leaf), "c"(sub));
}
static inline uint64_t read_cr0(void) { uint64_t v; asm volatile("mov %%cr0, %0" : "=r"(v)); return v; }
static inline void write_cr0(uint64_t v) { asm volatile("mov %0, %%cr0" :: "r"(v)); }
static inline uint64_t read_cr2(void) { uint64_t v; asm volatile("mov %%cr2, %0" : "=r"(v)); return v; }
static inline uint64_t read_cr3(void) { uint64_t v; asm volatile("mov %%cr3, %0" : "=r"(v)); return v; }
static inline void write_cr3(uint64_t v) { asm volatile("mov %0, %%cr3" :: "r"(v) : "memory"); }
static inline uint64_t read_cr4(void) { uint64_t v; asm volatile("mov %%cr4, %0" : "=r"(v)); return v; }
static inline void write_cr4(uint64_t v) { asm volatile("mov %0, %%cr4" :: "r"(v)); }
static inline uint64_t read_cr8(void) { uint64_t v; asm volatile("mov %%cr8, %0" : "=r"(v)); return v; }
static inline void write_cr8(uint64_t v) { asm volatile("mov %0, %%cr8" :: "r"(v)); }
static inline void sti(void) { asm volatile("sti" ::: "memory"); }
static inline void cli(void) { asm volatile("cli" ::: "memory"); }
static inline void invlpg(uintptr_t a) { asm volatile("invlpg (%0)" :: "r"(a) : "memory"); }
