/*
 * Paravirtual disk port for the firmware: one OUT moves any amount of data
 * between a disk image and guest memory, where AHCI and virtio-blk take several
 * exits per request. It works beside the device model of the same disk, which
 * the guest OS goes on to use. UVM_VMM_FASTBLK=0 hides it.
 *
 * OUT 0xB1D0 with the guest-physical address of a struct uvmblk_req runs that
 * request before the OUT returns; IN gives UVMBLK_MAGIC.
 */

#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/block_if.h>
#include <xhyve/inout.h>
#include <xhyve/pci_emul.h>
#include <xhyve/uvm_fastblk.h>
#include <xhyve/uvm_time.h>

#define UVMBLK_PORT	0xB1D0
#define UVMBLK_MAGIC	0x424D5655u

#define MAX_LENGTH	(1ULL << 30)
#define NSLOTS		32
#define PARALLEL_CHUNK	(4ULL << 20)
#define HIGHMEM_GPA	(1ULL << 32)

enum { OP_INFO, OP_READ, OP_WRITE, OP_FLUSH };
enum { ST_OK, ST_BAD_OP, ST_NO_DISK, ST_RANGE, ST_ADDRESS, ST_READ_ONLY, ST_IO };
enum { FL_READ_ONLY = 1, FL_AHCI = 2 };

struct uvmblk_req {
	uint32_t op;
	uint32_t slot;
	uint64_t offset;
	uint64_t gpa;
	uint64_t length;
	uint32_t status;
	uint32_t sector;
	uint64_t size;
	uint32_t flags;
	uint32_t pad;
};
CTASSERT(sizeof(struct uvmblk_req) == 56);

static struct {
	struct blockif_ctxt *bc;
	int ahci;
} disks[NSLOTS];

void
uvm_fastblk_register(struct pci_devinst *pi, struct blockif_ctxt *bc, int ahci)
{
	if (pi->pi_bus != 0 || pi->pi_func != 0 || pi->pi_slot >= NSLOTS)
		return;
	disks[pi->pi_slot].bc = bc;
	disks[pi->pi_slot].ahci = ahci;
}

/* Host address of a range that lies in guest RAM as a whole, or NULL. */
static uint8_t *
guest_ram(uint64_t gpa, uint64_t len)
{
	uint64_t start = 0, size = xh_vm_get_lowmem_size();

	if (gpa >= HIGHMEM_GPA) {
		start = HIGHMEM_GPA;
		size = xh_vm_get_highmem_size();
	}
	if (gpa - start >= size || len > size - (gpa - start))
		return (NULL);
	return (xh_vm_map_gpa(gpa, len));
}

static int
transfer(struct blockif_ctxt *bc, int write, uint8_t *buf, uint64_t offset, uint64_t length)
{
	size_t chunks = (size_t) ((length + PARALLEL_CHUNK - 1) / PARALLEL_CHUNK);
	__block volatile int failed = 0;

	if (write || chunks < 2)
		return (blockif_direct(bc, write, buf, (off_t) offset, length));
	dispatch_apply(chunks, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
		uint64_t at = i * PARALLEL_CHUNK;
		int err = blockif_direct(bc, 0, buf + at, (off_t) (offset + at),
		    min(length - at, PARALLEL_CHUNK));
		if (err != 0)
			failed = err;
	});
	return (failed);
}

static uint32_t
run_request(struct uvmblk_req *r)
{
	struct blockif_ctxt *bc;
	uint64_t size;
	uint8_t *buf;
	int write = r->op == OP_WRITE;

	if (r->op > OP_FLUSH)
		return (ST_BAD_OP);
	if (r->slot >= NSLOTS || (bc = disks[r->slot].bc) == NULL)
		return (ST_NO_DISK);
	size = (uint64_t) blockif_size(bc);
	if (r->op == OP_INFO) {
		r->sector = (uint32_t) blockif_sectsz(bc);
		r->size = size;
		r->flags = (blockif_is_ro(bc) ? FL_READ_ONLY : 0) |
		    (disks[r->slot].ahci ? FL_AHCI : 0);
		return (ST_OK);
	}
	if (r->op == OP_FLUSH)
		return (blockif_is_ro(bc) || blockif_direct_flush(bc) == 0 ? ST_OK : ST_IO);

	if (r->length > MAX_LENGTH || r->offset > size || r->length > size - r->offset)
		return (ST_RANGE);
	if (write && blockif_is_ro(bc))
		return (ST_READ_ONLY);
	if (r->length == 0)
		return (ST_OK);
	if ((buf = guest_ram(r->gpa, r->length)) == NULL)
		return (ST_ADDRESS);
	return (transfer(bc, write, buf, r->offset, r->length) == 0 ? ST_OK : ST_IO);
}

static int
fastblk_handler(int vcpu, int in, int port, int bytes, uint32_t *eax, UNUSED void *arg)
{
	struct uvmblk_req req;
	uint64_t t0;
	uint8_t *p;

	if (in) {
		*eax = port == UVMBLK_PORT && bytes == 4 ? UVMBLK_MAGIC : 0xffffffff;
		return (0);
	}
	if (port != UVMBLK_PORT || bytes != 4 ||
	    (p = guest_ram(*eax, sizeof(req))) == NULL)
		return (0);

	t0 = uvm_timeline ? mach_absolute_time() : 0;
	memcpy(&req, p, sizeof(req));
	req.status = run_request(&req);
	if (req.op == OP_INFO && req.status == ST_OK) {
		memcpy(p + offsetof(struct uvmblk_req, sector), &req.sector, sizeof(req.sector));
		memcpy(p + offsetof(struct uvmblk_req, size), &req.size, sizeof(req.size));
		memcpy(p + offsetof(struct uvmblk_req, flags), &req.flags, sizeof(req.flags));
	}
	memcpy(p + offsetof(struct uvmblk_req, status), &req.status, sizeof(req.status));
	if (uvm_timeline && vcpu == 0)
		uvm_time_disk(req.op == OP_READ || req.op == OP_WRITE ? req.length : 0,
		    mach_absolute_time() - t0);
	return (0);
}

void
uvm_fastblk_ports(void)
{
	const char *s = getenv("UVM_VMM_FASTBLK");
	struct inout_port iop;

	if (s != NULL && strcmp(s, "0") == 0)
		return;
	memset(&iop, 0, sizeof(iop));
	iop.name = "uvm-fastblk";
	iop.port = UVMBLK_PORT;
	iop.size = 4;
	iop.flags = IOPORT_F_INOUT;
	iop.handler = fastblk_handler;
	if (register_inout(&iop) != 0)
		fprintf(stderr, "uvm-vmm: port %#x is taken, no fast disk\n", UVMBLK_PORT);
}
