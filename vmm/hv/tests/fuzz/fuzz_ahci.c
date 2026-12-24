/*
 * A guest that does anything to an AHCI port: registers, command lists and
 * tables anywhere, every command to a disk (ATAPI=0) or a CD (ATAPI=1), and
 * stops and resets while they run.
 */
#include "../ahci.h"
#include "fuzz.h"
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#define IMAGE_SIZE (1u << 20)
#define DATA 0x40000u

extern const void *test_pci_de_ahci_hd, *test_pci_de_ahci_cd;
static struct ahci_drv drv = { .clb = 0x1000, .fb = 0x2000, .ct = 0x10000 };
static int image_fd;

int
LLVMFuzzerInitialize(int *argc, char ***argv)
{
	char image[] = "/tmp/fuzz-ahci-XXXXXX";

	(void)argc, (void)argv;
	fuzz_quiet();
	image_fd = mkstemp(image);
	CHECK(image_fd >= 0 && ftruncate(image_fd, IMAGE_SIZE) == 0);
	drv.dev = vm_add_device(ATAPI ? test_pci_de_ahci_cd : test_pci_de_ahci_hd, image);
	CHECK(drv.dev != NULL);
	unlink(image);
	return (0);
}

static void
command(struct in *in, int s)
{
	static const uint8_t ata[] = { 0xec, 0xa1, 0x60, 0x61, 0x25, 0x35, 0xc8, 0xca, 0xea, 0x06, 0x64, 0x2f, 0x47, 0xef, 0xc6, 0xe0 };
	static const uint8_t scsi[] = { 0x00, 0x03, 0x12, 0x1b, 0x1e, 0x25, 0x28, 0x43, 0x4a, 0x5a, 0xa0, 0xa8 };
	uint8_t how = in8(in), *f = slot_fis(&drv, s);
	int prds = how & 0x10 ? in8(in) & 0x7f : 1 + (how & 3);

	slot_cmd(&drv, s, ATAPI && (how & 0x20) == 0 ? 0xa0 : ata[in8(in) & 15], in16(in) & 0xfff, in8(in), prds);
	if (how & 0x40)
		for (int n = in8(in) & 15; n > 0; n--) {
			uint8_t at = in8(in) & 31;

			f[at] = in8(in);
		}
	if (ATAPI) {
		uint8_t *a = f + 0x40;

		in_bytes(in, a, 12);
		a[0] = scsi[a[0] % sizeof(scsi)];
	}
	for (int i = 0; i < prds; i++) {
		uint8_t p = in8(in);

		slot_prd(&drv, s, i, p == 0xff ? in64(in) : DATA + (p & 0x7f) * 1024u, p & 0x80 ? in32(in) : 1u + in16(in));
	}
	if (how & 0x80)
		slot_header(&drv, s, prds, in64(in));
}

int
LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	static const uint8_t regs[] = { 0x00, 0x04, 0x08, 0x0c, 0x10, 0x14, 0x18, 0x2c, 0x30, 0x34, 0x38, 0x3c, 0x40 };
	static const uint32_t run = AHCI_P_CMD_SUD | AHCI_P_CMD_POD | AHCI_P_CMD_FRE | AHCI_P_CMD_ST;
	struct in in = { data, data + size };
	struct pci_devinst *pi = &drv.dev->pi;
	struct stat st;

	hba_put(&drv, AHCI_GHC, AHCI_GHC_AE | AHCI_GHC_HR);
	hba_put(&drv, AHCI_GHC, AHCI_GHC_AE | AHCI_GHC_IE);
	port_put(&drv, AHCI_P_CLB, (uint32_t)drv.clb);
	port_put(&drv, AHCI_P_CLBU, 0);
	port_put(&drv, AHCI_P_FB, (uint32_t)drv.fb);
	port_put(&drv, AHCI_P_FBU, 0);
	port_put(&drv, AHCI_P_IE, ~0u);
	port_put(&drv, AHCI_P_CMD, run);
	for (int steps = 0; in_left(&in) && steps < 200; steps++) {
		uint8_t op = in8(&in);
		int s = op >> 5;

		switch (op & 15) {
		case 0:
			hba_put(&drv, in16(&in) & 0x7fc, in32(&in));
			break;
		case 1:
			(void)pi->pi_d->pe_barread(0, pi, 5, in16(&in) & 0x7ff, 1 << (s & 3));
			break;
		case 2:
			pi->pi_d->pe_barwrite(0, pi, 5, in16(&in) & 0x7ff, 1 << (s & 3), in64(&in));
			break;
		case 3:
			port_put(&drv, regs[in8(&in) % sizeof(regs)], in32(&in));
			break;
		case 4:
			port_put(&drv, AHCI_P_CMD, run & ~AHCI_P_CMD_ST);
			break;
		case 5:
			port_put(&drv, AHCI_P_CMD, (run & ~AHCI_P_CMD_ST) | AHCI_P_CMD_CLO);
			port_put(&drv, AHCI_P_CMD, run);
			break;
		case 6: {
			uint32_t a = in32(&in) % (RAM_SIZE - 256);

			in_bytes(&in, vm_ram + a, in8(&in));
			break;
		}
		case 7:
			usleep(50);
			break;
		case 8:
			hba_put(&drv, AHCI_GHC, AHCI_GHC_HR);
			break;
		default:
			command(&in, s);
			port_put(&drv, AHCI_P_SACT, (op & 16) ? 1u << s : 0);
			port_put(&drv, AHCI_P_CI, 1u << s);
			break;
		}
	}
	hba_put(&drv, AHCI_GHC, AHCI_GHC_AE | AHCI_GHC_HR);
	CHECK(fstat(image_fd, &st) == 0 && st.st_size == IMAGE_SIZE);
	return (0);
}
