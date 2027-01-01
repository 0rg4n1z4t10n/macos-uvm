/*
 * kcboot() without a VM: kcload KERNEL UUID ARGUMENTS MEMORY loads KERNEL as uvm-vmm would, into 2 GB of
 * "guest memory" that the file MEMORY holds afterwards, and prints the first processor's registers.
 * kcload_check.py compares them with the kernel's file.
 */
#include <fcntl.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/firmware/kcboot.h>
#include <xhyve/marks.h>

#define LOWMEM (2ull << 30)

static uint8_t *memory;

void *xh_vm_map_gpa(uint64_t gpa, size_t len) { return gpa + len <= LOWMEM ? memory + gpa : NULL; }
size_t xh_vm_get_lowmem_size(void) { return LOWMEM; }
size_t xh_vm_get_highmem_size(void) { return LOWMEM; }
int xh_vcpu_reset(int vcpu) { return vcpu; }
int xh_vm_set_desc(int vcpu, enum vm_reg_name reg, uint64_t base, uint32_t limit, uint32_t access)
{
	(void)vcpu;
	return printf("desc %d %#llx %#x %#x\n", reg, (unsigned long long)base, limit, access) < 0;
}
int xh_vm_set_register(int vcpu, enum vm_reg_name reg, uint64_t val)
{
	(void)vcpu;
	const char *name = reg == VM_REG_GUEST_RAX ? "rax" : reg == VM_REG_GUEST_RIP ? "rip" : reg == VM_REG_GUEST_CR0 ? "cr0" : NULL;
	return name != NULL ? printf("%s %#llx\n", name, (unsigned long long)val) < 0 : 0;
}
#undef uvm_mark
void uvm_mark(const char *name) { (void)name; }
uint64_t uvm_host_tsc_hz(void) { return 2000000000; }
/* A kernel kept from an earlier start (ready.c) isn't what is tried here. */
int ready_path(void) { return 0; }
bool fbuf_screen(uint64_t *address, uint32_t *width, uint32_t *height) { (void)address, (void)width, (void)height; return false; }
int ready_map(void) { return 0; }
void ready_save(void) {}

int
main(int argc, char **argv)
{
	int fd = argc == 5 ? open(argv[4], O_RDWR | O_CREAT | O_TRUNC, 0600) : -1;

	if (fd < 0 || ftruncate(fd, (off_t)LOWMEM) != 0 ||
	    (memory = mmap(NULL, LOWMEM, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0)) == MAP_FAILED) {
		fprintf(stderr, "kcload KERNEL UUID ARGUMENTS MEMORY\n");
		return 2;
	}
	if (kcboot_init(argv[1], argv[2], argv[3]) != 0)
		return 2;
	kcboot();
	return 0;
}
