#pragma once
/* The driver's side of an AHCI port with 32 command slots. */
#include "testvm.h"
#include <string.h>
#include <xhyve/ahci.h>

#define SLOTS 32
#define PORT0 0x100

struct ahci_drv {
	struct vm_dev *dev;
	uint64_t clb, fb, ct;	/* command list, received FISes, tables */
};

/* Room for each command's table: the FIS and up to 248 PRDs. */
#define CT_SIZE 4096u

static inline uint32_t hba_get(struct ahci_drv *a, uint32_t r) { return ((uint32_t)a->dev->pi.pi_d->pe_barread(0, &a->dev->pi, 5, r, 4)); }
static inline void hba_put(struct ahci_drv *a, uint32_t r, uint32_t v) { a->dev->pi.pi_d->pe_barwrite(0, &a->dev->pi, 5, r, 4, v); }
static inline uint32_t port_get(struct ahci_drv *a, uint32_t r) { return (hba_get(a, PORT0 + r)); }
static inline void port_put(struct ahci_drv *a, uint32_t r, uint32_t v) { hba_put(a, PORT0 + r, v); }

static inline uint8_t *slot_fis(struct ahci_drv *a, int s) { return (vm_ram + a->ct + (uint32_t)s * CT_SIZE); }

static inline void
slot_prd(struct ahci_drv *a, int s, int i, uint64_t gpa, uint32_t len)
{
	uint32_t prd[4] = { (uint32_t)gpa, (uint32_t)(gpa >> 32), 0, len - 1 };

	memcpy(slot_fis(a, s) + 0x80 + i * 16, prd, 16);
}

static inline void
slot_header(struct ahci_drv *a, int s, int prds, uint64_t ct)
{
	uint32_t h[8] = { 5 | (uint32_t)prds << 16, 0, (uint32_t)ct, (uint32_t)(ct >> 32) };

	memcpy(vm_ram + a->clb + (uint32_t)s * 32, h, 32);
}

/* An ATA command for 'count' sectors; NCQ commands have the count elsewhere. */
static inline void
slot_cmd(struct ahci_drv *a, int s, uint8_t cmd, uint64_t lba, uint32_t count, int prds)
{
	uint8_t *f = slot_fis(a, s);
	bool ncq = cmd == 0x60 || cmd == 0x61;

	memset(f, 0, 0x80);
	f[0] = 0x27;
	f[1] = 0x80;
	f[2] = cmd;
	for (int i = 0; i < 3; i++) {
		f[4 + i] = (uint8_t)(lba >> (8 * i));
		f[8 + i] = (uint8_t)(lba >> (24 + 8 * i));
	}
	f[7] = 0x40;
	f[ncq ? 3 : 12] = (uint8_t)count;
	f[ncq ? 11 : 13] = (uint8_t)(count >> 8);
	if (ncq)
		f[12] = (uint8_t)(s << 3);
	slot_header(a, s, prds, a->ct + (uint32_t)s * CT_SIZE);
}
