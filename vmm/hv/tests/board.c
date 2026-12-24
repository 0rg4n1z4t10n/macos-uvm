#include "board.h"
#include "check.h"
#include <errno.h>
#include <string.h>
#include <Hypervisor/hv.h>
#include <xhyve/acpi.h>
#include <xhyve/ioapic.h>
#include <xhyve/mevent.h>
#include <xhyve/pci_irq.h>
#include <xhyve/uart_emul.h>
#include <xhyve/xhyve.h>
#include <xhyve/marks.h>

void uvm_mark(const char *done) { (void)done; }

struct board board;
int guest_ncpus = 4;
static uint64_t rax;
static __thread struct { bool write; int size; uint64_t v; } op;

/* vmm_api.h */
int xh_vm_suspend(enum vm_suspend_how how) { *(how == VM_SUSPEND_RESET ? &board.resets : &board.poweroffs) += 1; return (0); }
int xh_vm_lapic_msi(uint64_t a, uint64_t m) { board.msi_addr = a; board.msi_data = m; board.msis++; return (0); }
int xh_vm_ioapic_assert_irq(int i) { board.ioapic[i & 63]++; return (0); }
int xh_vm_ioapic_deassert_irq(int i) { board.ioapic[i & 63]--; return (0); }
int xh_vm_ioapic_pincount(int *n) { *n = 24; return (0); }
int xh_vm_isa_assert_irq(int i, int g) { board.isa[i & 15]++; if (g >= 0) board.ioapic[g & 63]++; return (0); }
int xh_vm_isa_deassert_irq(int i, int g) { board.isa[i & 15]--; if (g >= 0) board.ioapic[g & 63]--; return (0); }
int xh_vm_isa_pulse_irq(int i, int g) { (void)i, (void)g; return (0); }
int xh_vm_isa_set_irq_trigger(int i, enum vm_intr_trigger t) { (void)i, (void)t; return (0); }
uint32_t xh_vm_get_lowmem_limit(void) { return (0xc0000000u); }
size_t xh_vm_get_lowmem_size(void) { return (LOWMEM); }
int xh_vm_get_register(int cpu, enum vm_reg_name reg, uint64_t *v) { (void)cpu, (void)reg; *v = rax; return (0); }
int xh_vm_set_register(int cpu, enum vm_reg_name reg, uint64_t v) { (void)cpu, (void)reg; rax = v; return (0); }
int xh_vm_restart_instruction(int cpu) { (void)cpu; return (0); }
int xh_vm_copy_setup(int cpu, struct vm_guest_paging *p, uint64_t gla, size_t len, int prot, struct iovec *iov, int n, int *fault) { (void)cpu, (void)p, (void)gla, (void)len, (void)prot, (void)iov, (void)n, (void)fault; return (EFAULT); }
void xh_vm_copyin(struct iovec *iov, void *dst, size_t len) { (void)iov, (void)dst, (void)len; }
void xh_vm_copyout(const void *src, struct iovec *iov, size_t len) { (void)src, (void)iov, (void)len; }
void xh_vm_inject_fault(int cpu, int vec, int valid, uint32_t code) { (void)cpu, (void)vec, (void)valid, (void)code; }
int vie_alignment_check(int cpl, int size, uint64_t cr0, uint64_t rf, uint64_t gla) { (void)cpl, (void)size, (void)cr0, (void)rf, (void)gla; return (0); }
int vie_calculate_gla(enum vm_cpu_mode m, enum vm_reg_name s, struct seg_desc *d, uint64_t o, int l, int a, int p, uint64_t *g) { (void)m, (void)s, (void)d, (void)o, (void)l, (void)a, (void)p, (void)g; return (-1); }
uint64_t vie_size2mask(int size) { return (size == 8 ? ~0ull : (1ull << (size * 8)) - 1); }

int
xh_vm_emulate_instruction(int cpu, uint64_t gpa, struct vie *vie, struct vm_guest_paging *p, mem_region_read_t rd, mem_region_write_t wr, void *arg)
{
	(void)vie, (void)p;
	return (op.write ? wr(NULL, cpu, gpa, op.v, op.size, arg) :
	    rd(NULL, cpu, gpa, &op.v, op.size, arg));
}

/* The rest of the VMM */
hv_return_t hv_vm_map(const void *u, uint64_t g, size_t s, unsigned f) { (void)u, (void)f; return ((g | s) & 4095 ? -1 : HV_SUCCESS); }
hv_return_t hv_vm_unmap(uint64_t g, size_t s) { (void)g, (void)s; return (HV_SUCCESS); }
void dsdt_line(const char *fmt, ...) { (void)fmt; }
void dsdt_fixup(int bus, uint16_t iobase, uint16_t iolimit, uint32_t membase32, uint32_t memlimit32, uint64_t membase64, uint64_t memlimit64) { (void)bus, (void)iobase, (void)iolimit, (void)membase32, (void)memlimit32, (void)membase64, (void)memlimit64; }
void dsdt_fixed_ioport(uint16_t a, uint16_t l) { (void)a, (void)l; }
void dsdt_fixed_irq(uint8_t i) { (void)i; }
void dsdt_fixed_mem32(uint32_t a, uint32_t l) { (void)a, (void)l; }
void dsdt_indent(int n) { (void)n; }
void dsdt_unindent(int n) { (void)n; }
void log_init(void) { }
void log_put(uint8_t c) { (void)c; }

static char events[16];
static int nevents;
struct mevent *mevent_add(int fd, enum ev_type t, void (*f)(int, enum ev_type, void *), void *p) { (void)fd, (void)t, (void)f, (void)p; return ((struct mevent *)(void *)&events[nevents++ & 15]); }
int mevent_enable(struct mevent *e) { CHECK(e != NULL); return (0); }
int mevent_disable(struct mevent *e) { CHECK(e != NULL); return (0); }
int mevent_delete(struct mevent *e) { CHECK(e != NULL); return (0); }

/* A device with three MSI-X interrupts: writing n to port 0 of BAR 0 sends n. */
static int
msix_init(struct pci_devinst *pi, char *opts)
{
	(void)opts;
	pci_set_cfgdata16(pi, PCIR_DEVICE, 0x1234);
	return (pci_emul_add_msixcap(pi, 3, 1) || pci_emul_alloc_bar(pi, 0, PCIBAR_IO, 16));
}

static void
msix_write(int cpu, struct pci_devinst *pi, int bar, uint64_t off, int size, uint64_t v)
{
	(void)cpu;
	if (bar == 0)
		pci_generate_msix(pi, (int)v);
	else
		(void)pci_emul_msix_twrite(pi, off, size, v);
}

static uint64_t
msix_read(int cpu, struct pci_devinst *pi, int bar, uint64_t off, int size)
{
	(void)cpu;
	return (bar == 0 ? 0 : pci_emul_msix_tread(pi, off, size));
}

static struct pci_devemu msix_device = {
	.pe_emu = "msix", .pe_init = msix_init, .pe_barwrite = msix_write, .pe_barread = msix_read
};
PCI_EMUL_SET(msix_device);

void
board_init(const char *const *slots)
{
	init_mem();
	init_inout();
	pci_irq_init();
	ioapic_init();
	for (; *slots != NULL; slots++)
		CHECK(pci_parse_slot(strdup(*slots)) == 0);
	CHECK(init_pci() == 0);
}

bool
board_io(bool is_in, int port, int bytes, uint32_t *v)
{
	struct vm_exit e = { 0 };

	e.exitcode = VM_EXITCODE_INOUT;
	e.u.inout.bytes = (uint16_t)(bytes & 7);
	e.u.inout.in = is_in;
	e.u.inout.port = (uint16_t)port;
	e.u.inout.eax = is_in ? 0 : *v;
	if (emulate_inout(0, &e, 0) != 0)
		return (false);
	if (is_in)
		*v = (uint32_t)rax;
	return (true);
}

uint32_t
in(int port, int bytes)
{
	uint32_t v;

	CHECK(board_io(true, port, bytes, &v));
	return (v);
}

void out(int port, int bytes, uint32_t v) { CHECK(board_io(false, port, bytes, &v)); }

uint64_t
mem_get(uint64_t gpa, int size)
{
	op.write = false;
	op.size = size;
	op.v = 0;
	CHECK(emulate_mem(0, gpa, NULL, NULL) == 0);
	return (op.v & vie_size2mask(size));
}

void
mem_put(uint64_t gpa, int size, uint64_t v)
{
	op.write = true;
	op.size = size;
	op.v = v;
	CHECK(emulate_mem(0, gpa, NULL, NULL) == 0);
}

static void cfg_addr(int slot, int reg) { out(0xcf8, 4, 0x80000000u | (uint32_t)slot << 11 | ((uint32_t)reg & 0xfc)); }
uint32_t cfg_get(int slot, int reg, int bytes) { cfg_addr(slot, reg); return (in(0xcfc + (reg & 3), bytes)); }
void cfg_put(int slot, int reg, int bytes, uint32_t v) { cfg_addr(slot, reg); out(0xcfc + (reg & 3), bytes, v); }
