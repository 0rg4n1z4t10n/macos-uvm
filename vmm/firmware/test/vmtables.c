/*
 * Write the ACPI and SMBIOS tables that uvm-vmm leaves at 0xF1000 for its
 * firmware, using uvm-vmm's own code, so that QEMU can load them.
 * Usage: vmtables OUT LOWMEM_BYTES HIGHMEM_BYTES NCPU (load OUT at 0xF1000)
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xhyve/acpi.h>
#include <xhyve/smbiostbl.h>

const char *guest_uuid_str, *vmname = "uvm-test";
int guest_ncpus;
uint64_t pci_ecfg_base(void) { return 0xE0000000; }
void pci_write_dsdt(void) { }

static uint8_t mem[0xF000];
static size_t lowmem, highmem;

void *paddr_guest2host(uintptr_t a, size_t len) { (void)len; return mem + (a - 0xF1000); }
size_t xh_vm_get_lowmem_size(void) { return lowmem; }
size_t xh_vm_get_highmem_size(void) { return highmem; }
int xh_vm_get_hpet_capabilities(uint32_t *c) { *c = 0x80860701; return 0; }

int main(int argc, char **argv)
{
	FILE *f;
	if (argc != 5 || !(f = fopen(argv[1], "wb")))
		return 1;
	lowmem = strtoull(argv[2], NULL, 0);
	highmem = strtoull(argv[3], NULL, 0);
	guest_ncpus = atoi(argv[4]);
	if (smbios_build() || acpi_build(atoi(argv[4])))
		return 1;
	fwrite(mem, 1, sizeof mem, f);
	return fclose(f);
}
