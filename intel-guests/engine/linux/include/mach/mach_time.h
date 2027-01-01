/* Apple's clock, from the counter that the VM sees too. The machine under this Linux has to run it at 24 MHz, as Apple's do. */
#pragma once
#include <stdint.h>

#define KERN_SUCCESS 0
typedef struct { uint32_t numer, denom; } mach_timebase_info_data_t;

static inline int mach_timebase_info(mach_timebase_info_data_t *_Nonnull info) {
	info->numer = 125;
	info->denom = 3;
	return KERN_SUCCESS;
}

static inline uint64_t mach_absolute_time(void) {
	uint64_t t;
	__asm__ volatile("isb; mrs %0, cntvct_el0" : "=r"(t));
	return t;
}
