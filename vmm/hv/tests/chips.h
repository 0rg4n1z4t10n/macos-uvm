#pragma once
/* The interrupt controllers and timers of vmm/io, connected as in a VM. */
#include <stdbool.h>
#include <stdint.h>
#include "../linux/include/compat.h"
#include <xhyve/support/apicreg.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm.h>
#include <xhyve/vmm/vmm_callout.h>
#include <xhyve/vmm/vmm_lapic.h>
#include <xhyve/vmm/io/vatpic.h>
#include <xhyve/vmm/io/vatpit.h>
#include <xhyve/vmm/io/vhpet.h>
#include <xhyve/vmm/io/vioapic.h>
#include <xhyve/vmm/io/vlapic.h>
#include <xhyve/vmm/io/vlapic_priv.h>
#include <xhyve/vmm/io/vpmtmr.h>
#include <xhyve/vmm/io/vrtc.h>

#define CHIP_CPUS 2

struct vm {
	struct vlapic *lapic[CHIP_CPUS + 1]; /* the last one: all CPUs that never start */
	struct vatpic *atpic;
	struct vatpit *atpit;
	struct vhpet *hpet;
	struct vioapic *ioapic;
	struct vpmtmr *pmtmr;
	struct vrtc *rtc;
	struct vm_exit exit[CHIP_CPUS];
	uint64_t rax;
	int extint[CHIP_CPUS + 1], nmi, fault;
};

struct vm *chips_new(void);
void chips_free(struct vm *vm);

/* False if the VMM would have ended. */
bool port_io(struct vm *vm, bool in, int port, int bytes, uint32_t *v);
uint32_t io_in(struct vm *vm, int port, int bytes);
void io_out(struct vm *vm, int port, int bytes, uint32_t v);
uint32_t lapic_get(struct vm *vm, int cpu, uint32_t off);
void lapic_put(struct vm *vm, int cpu, uint32_t off, uint32_t v);
uint64_t hpet_get(struct vm *vm, uint32_t off, int size);
void hpet_put(struct vm *vm, uint32_t off, int size, uint64_t v);
uint32_t ioapic_get(struct vm *vm, uint32_t reg);
void ioapic_put(struct vm *vm, uint32_t reg, uint32_t v);
uint8_t rtc_get(struct vm *vm, uint8_t reg);
void rtc_put(struct vm *vm, uint8_t reg, uint8_t v);

/* What the CPU does at each entry: the vector it takes, or -1. */
int cpu_intr(struct vm *vm, int cpu);
int cpu_wait_intr(struct vm *vm, int cpu, int ms);
