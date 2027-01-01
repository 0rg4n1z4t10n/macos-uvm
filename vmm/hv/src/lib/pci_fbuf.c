/*-
 * Copyright (c) 2015 Nahanni Systems, Inc.
 * Copyright (c) 2018 Joyent, Inc.
 * Copyright (c) 2026 macos-uvm authors
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES ARE DISCLAIMED. See LICENSE.hyperkit.
 */

/*
 * bhyve framebuffer device (from FreeBSD's usr.sbin/bhyve/pci_fbuf.c),
 * without VNC. bhyve's UEFI (BhyveRfbDxe) turns it into a GOP, which macOS's
 * boot.efi and kernel need. BAR0 holds the mode registers, BAR1 the 32-bit
 * framebuffer, mapped straight into the guest with Hypervisor.framework.
 *
 *   -s <slot>,fbuf[,w=1280,h=800][,dump=DIR]
 *
 * dump=DIR writes DIR/fb-NNN.ppm every 5 s, for headless runs.
 */

#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <pthread.h>
#include <sys/mman.h>
#include <Hypervisor/hv.h>
#include <xhyve/support/misc.h>
#include <xhyve/support/pcireg.h>
#include <xhyve/pci_emul.h>
#include <xhyve/fbuf.h>

#define	DMEMSZ		128
#define	FB_SIZE		(32 * 1024 * 1024)

struct fbuf_sc {
	struct {
		uint32_t fbsize;
		uint16_t width;
		uint16_t height;
		uint16_t depth;
		uint16_t refreshrate;
		uint8_t  reserved[116];
	} __attribute__((packed)) regs;
	pthread_mutex_t mtx;
	uint8_t *fb;
	uint64_t fbaddr;
	char *dumpdir;
};

static struct fbuf_sc *fbuf_one;

static void
fbuf_write(int vcpu, struct pci_devinst *pi, int baridx, uint64_t offset,
    int size, uint64_t value)
{
	struct fbuf_sc *sc = pi->pi_arg;
	static int warned;
	(void)vcpu;

	/* BAR1 should be mapped straight into the guest; if an access still
	 * traps here, serve it from the same memory (slow but correct). */
	if (baridx == 1 && offset + (uint64_t)size <= FB_SIZE) {
		if (warned++ < 4) {
			hv_return_t u = -1, m = -1;
			if (sc->fbaddr) {
				u = hv_vm_unmap(sc->fbaddr, FB_SIZE);
				m = hv_vm_map(sc->fb, sc->fbaddr, FB_SIZE,
				    HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC);
			}
			fprintf(stderr, "fbuf: BAR1 write emulated at +0x%llx (mapped at 0x%llx); remap: unmap=%#x map=%#x\n",
			    (unsigned long long) offset, (unsigned long long) sc->fbaddr, u, m);
		}
		memcpy((uint8_t *)sc->fb + offset, &value, (size_t)size);
		return;
	}
	if (baridx != 0 || offset + (uint64_t)size > DMEMSZ)
		return;
	pthread_mutex_lock(&sc->mtx);
	memcpy((uint8_t *)&sc->regs + offset, &value, (size_t)size);
	pthread_mutex_unlock(&sc->mtx);
}

static uint64_t
fbuf_read(int vcpu, struct pci_devinst *pi, int baridx, uint64_t offset,
    int size)
{
	struct fbuf_sc *sc = pi->pi_arg;
	uint64_t value = 0;
	(void)vcpu;

	if (baridx == 1 && offset + (uint64_t)size <= FB_SIZE) {
		static int rwarned;
		if (rwarned++ < 4)
			fprintf(stderr, "fbuf: BAR1 read emulated at +0x%llx (mapped at 0x%llx)\n",
			    (unsigned long long) offset, (unsigned long long) sc->fbaddr);
		memcpy(&value, (uint8_t *)sc->fb + offset, (size_t)size);
		return (value);
	}
	if (baridx != 0 || offset + (uint64_t)size > DMEMSZ)
		return (0);
	pthread_mutex_lock(&sc->mtx);
	memcpy(&value, (uint8_t *)&sc->regs + offset, (size_t)size);
	pthread_mutex_unlock(&sc->mtx);
	return (value);
}

static void
fbuf_baraddr(struct pci_devinst *pi, int baridx, int enabled, uint64_t address)
{
	struct fbuf_sc *sc = pi->pi_arg;

	fprintf(stderr, "fbuf: BAR%d %s at 0x%llx\n", baridx,
	    enabled ? "on" : "off", (unsigned long long) address);
	if (baridx != 1)
		return;
	if (sc->fbaddr) {
		fprintf(stderr, "fbuf: hv_vm_unmap at 0x%llx: %#x\n",
		    (unsigned long long) sc->fbaddr, hv_vm_unmap(sc->fbaddr, FB_SIZE));
		sc->fbaddr = 0;
	}
	if (enabled && address) {
		hv_return_t r = hv_vm_map(sc->fb, address, FB_SIZE,
		    HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC);
		if (r == HV_SUCCESS)
			sc->fbaddr = address;
		fprintf(stderr, "fbuf: hv_vm_map at 0x%llx: %#x\n", address, r);
	}
}

static void *
fbuf_dumper(void *arg)
{
	struct fbuf_sc *sc = arg;
	char path[1024];
	int n = 0;

	uint64_t last = 0;
	struct timespec t0;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	for (int tick = 1;; tick++) {
		/* every 250 ms: note when the picture changes, for boot timing
		 * without a serial console; every 5 s: dump it */
		usleep(250000);
		unsigned w = sc->regs.width, h = sc->regs.height;
		if (w == 0 || h == 0 || (size_t)w * h * 4 > FB_SIZE)
			continue;
		uint64_t sum = 1469598103934665603ULL;
		for (size_t i = 0; i < (size_t)w * h; i += 61)
			sum = (sum ^ ((uint32_t *)sc->fb)[i]) * 1099511628211ULL;
		if (sum != last) {
			struct timespec t;
			clock_gettime(CLOCK_MONOTONIC, &t);
			fprintf(stderr, "fbuf: picture changed at %.2f s\n",
			    (double)(t.tv_sec - t0.tv_sec) + (double)(t.tv_nsec - t0.tv_nsec) / 1e9);
			last = sum;
		}
		if (tick % 20)
			continue;
		n += 5;
		snprintf(path, sizeof path, "%s/fb-%03d.ppm", sc->dumpdir, n);
		FILE *f = fopen(path, "wb");
		if (!f)
			continue;
		fprintf(f, "P6\n%u %u\n255\n", w, h);
		for (size_t i = 0; i < (size_t)w * h; i++) {
			uint8_t *px = sc->fb + i * 4;	/* BGRX */
			uint8_t rgb[3] = { px[2], px[1], px[0] };
			fwrite(rgb, 1, 3, f);
		}
		fclose(f);
	}
	return (NULL);
}

bool
fbuf_screen(uint64_t *address, uint32_t *width, uint32_t *height)
{
	if (fbuf_one == NULL || fbuf_one->fbaddr == 0)
		return (false);
	*address = fbuf_one->fbaddr, *width = fbuf_one->regs.width, *height = fbuf_one->regs.height;
	return (true);
}

static int
fbuf_init(struct pci_devinst *pi, char *opts)
{
	struct fbuf_sc *sc;
	char *o, *tok, *s;

	if (fbuf_one) {
		fprintf(stderr, "fbuf: only one framebuffer is allowed\n");
		return (-1);
	}
	sc = calloc(1, sizeof *sc);
	pthread_mutex_init(&sc->mtx, NULL);
	sc->fb = mmap(NULL, FB_SIZE, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	if (sc->fb == MAP_FAILED)
		return (-1);
	sc->regs.fbsize = FB_SIZE;
	sc->regs.width = 1024;
	sc->regs.height = 768;
	sc->regs.depth = 32;
	if (opts) {
		s = o = strdup(opts);
		while ((tok = strsep(&s, ",")) != NULL) {
			if (strncmp(tok, "w=", 2) == 0)
				sc->regs.width = (uint16_t)atoi(tok + 2);
			else if (strncmp(tok, "h=", 2) == 0)
				sc->regs.height = (uint16_t)atoi(tok + 2);
			else if (strncmp(tok, "dump=", 5) == 0)
				sc->dumpdir = strdup(tok + 5);
		}
		free(o);
	}
	pi->pi_arg = sc;
	pci_set_cfgdata16(pi, PCIR_DEVICE, 0x40FB);
	pci_set_cfgdata16(pi, PCIR_VENDOR, 0xFB5D);
	pci_set_cfgdata8(pi, PCIR_CLASS, PCIC_DISPLAY);
	pci_set_cfgdata8(pi, PCIR_SUBCLASS, PCIS_DISPLAY_VGA);
	pci_emul_alloc_bar(pi, 0, PCIBAR_MEM32, DMEMSZ);
	pci_emul_alloc_bar(pi, 1, PCIBAR_MEM32, FB_SIZE);
	pci_emul_add_msicap(pi, 4);
	if (sc->dumpdir) {
		pthread_t t;
		pthread_create(&t, NULL, fbuf_dumper, sc);
	}
	fbuf_one = sc;
	return (0);
}

static struct pci_devemu pci_fbuf = {
	.pe_emu = "fbuf",
	.pe_init = fbuf_init,
	.pe_barwrite = fbuf_write,
	.pe_barread = fbuf_read,
	.pe_baraddr = fbuf_baraddr,
	.pe_always_decode = 1,
};
PCI_EMUL_SET(pci_fbuf);
