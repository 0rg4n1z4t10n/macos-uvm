/*
 * Kernel entry capture and replay, the first step towards entering the macOS
 * kernel without firmware or boot loader.
 *
 * UVM_VMM_KDUMP=DIR: when the boot processor turns paging on again after
 * leaving long mode (the kernel's own switch to 64-bit mode, right after
 * boot.efi entered it in 32-bit protected mode), write its registers to
 * DIR/regs and guest memory to DIR/mem (sparse, at offset = guest physical
 * address). UVM_VMM_KDUMP_EXIT=1 then stops the VMM.
 *
 * UVM_VMM_KLOAD=DIR: start the boot processor from such a capture instead of
 * the firmware's reset vector.
 */

#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/uvm_kboot.h>

#define PG 4096ull
#define GB4 0x100000000ull

static const struct { const char *name; enum vm_reg_name reg; } regs[] = {
	{"rax", VM_REG_GUEST_RAX}, {"rbx", VM_REG_GUEST_RBX}, {"rcx", VM_REG_GUEST_RCX},
	{"rdx", VM_REG_GUEST_RDX}, {"rsi", VM_REG_GUEST_RSI}, {"rdi", VM_REG_GUEST_RDI},
	{"rbp", VM_REG_GUEST_RBP}, {"r8", VM_REG_GUEST_R8}, {"r9", VM_REG_GUEST_R9},
	{"r10", VM_REG_GUEST_R10}, {"r11", VM_REG_GUEST_R11}, {"r12", VM_REG_GUEST_R12},
	{"r13", VM_REG_GUEST_R13}, {"r14", VM_REG_GUEST_R14}, {"r15", VM_REG_GUEST_R15},
	{"efer", VM_REG_GUEST_EFER}, {"cr4", VM_REG_GUEST_CR4}, {"cr3", VM_REG_GUEST_CR3},
	{"cr0", VM_REG_GUEST_CR0}, {"rsp", VM_REG_GUEST_RSP}, {"rflags", VM_REG_GUEST_RFLAGS},
	{"rip", VM_REG_GUEST_RIP},
};

static const struct { const char *name; enum vm_reg_name reg; } segs[] = {
	{"cs", VM_REG_GUEST_CS}, {"ds", VM_REG_GUEST_DS}, {"es", VM_REG_GUEST_ES},
	{"ss", VM_REG_GUEST_SS}, {"fs", VM_REG_GUEST_FS}, {"gs", VM_REG_GUEST_GS},
	{"ldtr", VM_REG_GUEST_LDTR}, {"tr", VM_REG_GUEST_TR},
	{"gdtr", VM_REG_GUEST_GDTR}, {"idtr", VM_REG_GUEST_IDTR},
};

static int left_long_mode;

static int
zero_page(const uint64_t *p)
{
	for (size_t i = 0; i < PG / 8; i++)
		if (p[i])
			return 0;
	return 1;
}

static uint64_t
dump_range(int fd, uint64_t gpa, uint64_t len)
{
	uint64_t n = 0;
	for (uint64_t off = 0; off < len; off += PG) {
		const uint64_t *p = xh_vm_map_gpa(gpa + off, PG);
		if (p == NULL || zero_page(p))
			continue;
		if (pwrite(fd, p, PG, (off_t)(gpa + off)) != (ssize_t)PG)
			return n;
		n++;
	}
	return n;
}

static void
dump(int vcpu, const char *dir)
{
	char path[1024];
	uint64_t v;
	struct seg_desc sd;
	FILE *f;
	int fd;

	snprintf(path, sizeof(path), "%s/regs", dir);
	if ((f = fopen(path, "w")) == NULL) {
		fprintf(stderr, "uvm-kboot: %s: %s\r\n", path, strerror(errno));
		return;
	}
	for (size_t i = 0; i < sizeof(regs) / sizeof(regs[0]); i++) {
		uvm_vmx_getreg(vcpu, regs[i].reg, &v);
		fprintf(f, "%s 0x%llx\n", regs[i].name, (unsigned long long)v);
	}
	for (size_t i = 0; i < sizeof(segs) / sizeof(segs[0]); i++) {
		uvm_vmx_getdesc(vcpu, segs[i].reg, &sd);
		v = 0;
		if (segs[i].reg != VM_REG_GUEST_GDTR && segs[i].reg != VM_REG_GUEST_IDTR)
			uvm_vmx_getreg(vcpu, segs[i].reg, &v);
		fprintf(f, "seg %s 0x%llx 0x%llx 0x%x 0x%x\n", segs[i].name,
		    (unsigned long long)v, (unsigned long long)sd.base, sd.limit, sd.access);
	}
	fprintf(f, "lowmem 0x%zx\nhighmem 0x%zx\n", xh_vm_get_lowmem_size(), xh_vm_get_highmem_size());
	fclose(f);

	snprintf(path, sizeof(path), "%s/mem", dir);
	if ((fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644)) < 0) {
		fprintf(stderr, "uvm-kboot: %s: %s\r\n", path, strerror(errno));
		return;
	}
	v = dump_range(fd, 0, xh_vm_get_lowmem_size());
	v += dump_range(fd, GB4, xh_vm_get_highmem_size());
	close(fd);
	fprintf(stderr, "uvm-kboot: kernel entry captured in %s (%llu pages)\r\n", dir, (unsigned long long)v);
}

void
uvm_kboot_memdump(const char *dir)
{
	char path[1024];
	uint64_t n;
	int fd;

	mkdir(dir, 0755);
	snprintf(path, sizeof(path), "%s/mem", dir);
	if ((fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644)) < 0) {
		fprintf(stderr, "uvm-kboot: %s: %s\r\n", path, strerror(errno));
		return;
	}
	n = dump_range(fd, 0, xh_vm_get_lowmem_size());
	n += dump_range(fd, GB4, xh_vm_get_highmem_size());
	close(fd);
	fprintf(stderr, "uvm-kboot: guest memory dumped to %s (%llu pages)\r\n", dir, (unsigned long long)n);
}

void
uvm_kboot_cr0(int vcpu, uint64_t old_efer, uint64_t new_cr0)
{
	static const char *dir;
	static int done;

	if (vcpu != 0 || done)
		return;
	if (dir == NULL && (dir = getenv("UVM_VMM_KDUMP")) == NULL) {
		done = 1;
		return;
	}
	if (!(new_cr0 & 0x80000000u)) {
		if (old_efer & 0x400)
			left_long_mode = 1;
		return;
	}
	if (!left_long_mode || !(old_efer & 0x100))
		return;
	done = 1;
	dump(vcpu, dir);
	if (getenv("UVM_VMM_KDUMP_EXIT"))
		exit(0);
}

static int
load_range(int fd, uint64_t gpa, uint64_t len)
{
	uint64_t buf[PG / 8];
	for (uint64_t off = 0; off < len; off += PG) {
		ssize_t r = pread(fd, buf, PG, (off_t)(gpa + off));
		if (r <= 0)
			break;
		if (zero_page(buf))
			continue;
		void *p = xh_vm_map_gpa(gpa + off, PG);
		if (p == NULL)
			return -1;
		memcpy(p, buf, (size_t)r);
	}
	return 0;
}

uint64_t
uvm_kboot_load(int vcpu, uint64_t rip)
{
	const char *dir = getenv("UVM_VMM_KLOAD");
	char path[1024], name[16];
	unsigned long long v, base;
	unsigned int limit, access;
	char line[256];
	FILE *f;
	int fd;

	if (dir == NULL || vcpu != 0)
		return rip;
	snprintf(path, sizeof(path), "%s/mem", dir);
	if ((fd = open(path, O_RDONLY)) < 0 ||
	    load_range(fd, 0, xh_vm_get_lowmem_size()) < 0 ||
	    load_range(fd, GB4, xh_vm_get_highmem_size()) < 0) {
		fprintf(stderr, "uvm-kboot: can't load %s\r\n", path);
		exit(1);
	}
	close(fd);
	snprintf(path, sizeof(path), "%s/regs", dir);
	if ((f = fopen(path, "r")) == NULL) {
		fprintf(stderr, "uvm-kboot: %s: %s\r\n", path, strerror(errno));
		exit(1);
	}
	while (fgets(line, sizeof(line), f)) {
		if (sscanf(line, "seg %15s 0x%llx 0x%llx 0x%x 0x%x", name, &v, &base, &limit, &access) == 5) {
			for (size_t i = 0; i < sizeof(segs) / sizeof(segs[0]); i++)
				if (strcmp(name, segs[i].name) == 0) {
					xh_vm_set_desc(vcpu, segs[i].reg, base, limit, access);
					if (segs[i].reg != VM_REG_GUEST_GDTR && segs[i].reg != VM_REG_GUEST_IDTR)
						xh_vm_set_register(vcpu, segs[i].reg, v);
				}
		} else if (sscanf(line, "%15s 0x%llx", name, &v) == 2) {
			for (size_t i = 0; i < sizeof(regs) / sizeof(regs[0]); i++)
				if (strcmp(name, regs[i].name) == 0) {
					xh_vm_set_register(vcpu, regs[i].reg, v);
					if (regs[i].reg == VM_REG_GUEST_RIP)
						rip = v;
				}
		}
	}
	fclose(f);
	left_long_mode = 1;
	fprintf(stderr, "uvm-kboot: starting from the capture in %s at rip 0x%llx\r\n", dir, (unsigned long long)rip);
	return rip;
}
