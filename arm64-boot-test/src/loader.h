#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint8_t *data;
    size_t len;
} blob;

typedef struct {
    uint64_t ram_base, ram_size;
    uint64_t gicd, gicd_size, gicr, gicr_size;
    uint64_t uart, rtc;
    int cpus;
    uint64_t timebase;
    int minimal_tree;
    uint64_t ecam, ecam_size, pci_mem, pci_mem_size, msi_frame; /* no PCI when ecam is 0 */
    uint64_t soc; /* where the devices start, if not where Apple's tree says */
} machine;

typedef struct {
    blob kernel, devicetree, trustcache, ramdisk;
    const char *bootargs;
    uint64_t sip_flags;
    uint8_t seed[256];
    uint64_t machine_id; /* the platform's UUID comes from it */
    unsigned slide_blocks;
    bool ramdisk_elsewhere;
    const uint32_t *sites; /* offsets of the key calls, when the kernel is put in place by the caller */
    int nsites;
    uint32_t sleep_at, sleep_ms, root_check_at, halt_at, storage_at[3], variant_at, page_check_at, release_type_at, console_at[2], clock_at, counted_at; /* likewise, for the places below; 0 if there is none */
    int darwin; /* likewise, the kernel's own version */
    const char *root_volume; /* the UUID of the partition to start from; NULL starts the RAM disk */
    bool key_storage; /* the tree promises a storage for the key store */
    bool graphics; /* keep the graphics card and its surface mapper in the tree */
    bool fine; /* the screen has two pixels for each point */
    bool clock_now; /* the tree has the device that macOS's clock driver looks for */
    const char *tree_values; /* "node/property=number ...", set last */
} boot_inputs;

/* macOS 11's driver for the graphics card looks in the card's node for how fine the screen is, in pixels per inch, and knows no other way. Without it a fine screen shows everything at half its size. */
#define FINE_SCREEN 254

#define MAX_SITES 64
#define HALTED 2 /* the number of the hypervisor call put where the kernel halts; 1 asks for keys */
#define MAX_KEXTS 512
#define RELEASE_TYPE_SIZE 48
#define MAX_SSBS 16
#define MAX_OWN 32

typedef struct {
    uint64_t entry_pa, bootargs_pa, kc_pa, kc_va, kc_size, tc_pa, dt_pa, dt_size, ramdisk_pa, top_pa, virt_base;
    uint64_t load_start;
    uint64_t aes_pa[2];
    uint32_t aes_irq;
    bool pci_lines; /* the guest knows no message interrupts (macOS 12 and 13): its tree says from which number on each PCI device has a line */
    uint32_t pci_line_base;
    struct { uint64_t pa, len; uint32_t irq; } graphics[2]; /* the card, the surface mapper */
    int nsites;
    uint64_t site_va[MAX_SITES];
    uint64_t sleep_va; /* the instruction that sets how long Image4 sleeps after each write, 0 if it wasn't found */
    unsigned sleep_ms;
    uint64_t root_check_va; /* the branch taken when the root disk isn't sealed by Apple, 0 if it wasn't found */
    uint64_t storage_va[3]; /* what loads and what saves the key store's data, and the kernel's sleep; 0 if one wasn't found */
    uint64_t counted_va; /* where the graphics driver counts a shared picture's memory a second time, 0 if it doesn't */
    uint64_t clock_va; /* where the clock driver sets how long it waits after the first network card, 0 if it wasn't found */
    uint64_t halt_va; /* the instruction after the kernel's last word at a shutdown, 0 if it wasn't found */
    uint64_t variant_va; /* what launchd has told the kernel about the kind of system, 0 if it wasn't found */
    uint64_t page_check_va; /* the function that compares a page of a signed file with its hash, 0 if it wasn't found */
    uint64_t release_type_va; /* where launchd tells a kernel of macOS 12 to 15 that this is a restore system, 0 if it wasn't found or isn't needed */
    uint64_t console_va[2]; /* what writes the console's number when a screen is opened and closed, in a kernel of macOS 11; 0 if not found */
    int nssbs;
    uint64_t ssbs_va[MAX_SSBS]; /* where a kernel up to macOS 13.3.1 expects a bit that newer processors don't have */
    int nown;
    uint64_t own_va[MAX_OWN]; /* where the kernel uses registers for Intel programs that a VM doesn't have */
    uint64_t vram_size; /* the display's memory, which the kernel doesn't manage */
    int darwin; /* its version, 2104 for 21.4: 21 is macOS 12, 25 is 26; 0 if it doesn't say */
    bool old_nvram;
    int nkexts;
    struct { char name[96]; uint64_t lo, hi; } kexts[MAX_KEXTS];
    char kernel_uuid[40];
    char error[256];
} boot_layout;

/* The number of the call for pointer-authentication keys at CALL, whose word is "hvc #0": 0 to 6, or -1 if the instructions before it don't say. */
int key_call_at(const uint8_t *call);
/* Changes the kernel's calls for keys, whose answer from the framework would stop it. SHARED: nobody answers, and all programs share the keys; else our monitor answers by "hvc #1".
 * Unless ALL is set, the calls that ask for what this machine hasn't got are left out. Returns how many. */
int key_calls_change(uint8_t *ram, const boot_layout *l, bool shared, bool all);

/* Unwraps an IM4P container; *lzfse is set when the payload still has to be decompressed to *raw_size bytes. */
int im4p_payload(blob in, blob *payload, char type[5], int *lzfse, size_t *raw_size);

/* Fills `ram` (machine.ram_size bytes, zeroed) with everything the kernel needs. 0 on success. */
int boot_place(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out);
/* From now on the kernel takes each page of a signed file as it is, without computing its hash. False if the place isn't known. */
bool pages_unchecked(uint8_t *ram, const boot_layout *l);
bool numbers_compared(uint8_t *ram, const boot_layout *l); /* in its place */
bool clock_waits_no_second(uint8_t *ram, const boot_layout *l);
void find_counted_twice(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out);
bool pictures_counted_once(uint8_t *ram, const boot_layout *l);
bool storage_answers_late(uint8_t *ram, const boot_layout *l, uint16_t ms);
/* Programs ask libSystem whether they run in recovery (os_variant_is_basesystem). launchd finds out once and leaves the answer in the kernel, where the others read it. This changes
 * it to no, for programs that start later. False if launchd hasn't answered yet. */
bool not_recovery(uint8_t *ram, const boot_layout *l);
/* For a processor without FEAT_SSBS: the kernel no longer expects its bit in SCTLR_EL1. Returns in how many places. */
uint64_t lab_jump(const uint8_t *k, size_t klen, const char *words, uint32_t *always);
int lab_branches(const uint8_t *k, size_t klen, const char *words, uint64_t *at, int most);
int without_ssbs(uint8_t *ram, const boot_layout *l);
int without_own_registers(uint8_t *ram, const boot_layout *l);
/* Registers that macOS's kernel leaves alone: SCXTNUM_EL1 and AMAIR_EL1. */
static const uint32_t spare_registers[] = {3 << 14 | 13 << 7 | 7, 3 << 14 | 10 << 7 | 3 << 3};
bool order_kept(uint8_t *ram, const boot_layout *l, uint32_t kept); /* before without_own_registers */
/* Tells the kernel that it's a restore system, as Apple's launchd does later. False if it knows or the place wasn't found. */
bool is_restore_system(uint8_t *ram, const boot_layout *l);
/* The kernel no longer switches its console when a screen without a graphics card is opened. False if the places weren't found. */
bool screen_can_open(uint8_t *ram, const boot_layout *l);

const char *boot_symbol(const boot_layout *l, uint64_t pc);
