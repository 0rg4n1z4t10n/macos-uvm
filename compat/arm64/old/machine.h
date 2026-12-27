#pragma once
#include "chip.h"
#include "place.h"
#include <Hypervisor/Hypervisor.h>
#include <stdbool.h>
#include <stdlib.h>

/* What the monitor asks when old_machine is set. */
/* SCXTNUM_EL1, where the processor has it: a number for software alone, which no part of macOS 11 names. */
static inline uint32_t spare_register(void) {
    uint64_t v = 0;
    hv_vcpu_config_t config = hv_vcpu_config_create();
    return !getenv("UVM_NO_SPARE") && !hv_vcpu_config_get_feature_reg(config, HV_FEATURE_REG_ID_AA64PFR0_EL1, &v) && (v >> 56 & 15) >= 2 ? CHIP_REG(3, 0, 13, 0, 7) : 0;
}

void old_defaults(machine *m);
void old_pci(machine *m);
void old_start(const machine *m, uint64_t clock_offset, void (*print)(char));

void old_new_processor(int id, hv_vcpu_t cpu);
/* Before each time that a processor goes on: hands it what waits for it. */
void old_before(int id);
void old_timer(int id);
/* The guest's processor waits for an interrupt. */
void old_sleep(int id);
/* Wakes a processor and takes it out of the guest. */
void old_poke(int id);
/* False if nothing of this machine is there. *STARTS gets the processors that the kernel asked for, a bit each. */
bool old_access(int id, uint64_t pc, uint64_t pa, unsigned size, bool write, uint64_t *value, unsigned *starts);
uint64_t old_register(int id, uint64_t pc, uint64_t esr, uint64_t value);
/* An interrupt line that rises once, and message NUMBER of a PCI device. */
void old_line(void *with, uint32_t line);
void old_message(void *with, uint32_t number);
