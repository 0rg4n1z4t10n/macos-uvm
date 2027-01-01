#pragma once

#include <stdbool.h>
#include <stdint.h>

int kcboot_init(char *kc, char *uuid, char *cmdline);
uint64_t kcboot(void);
/* OS X 10.7 and older take the processor's clock for the bus clock times a ratio, also where a VMM tells them the clock. */
extern bool kcboot_clock_by_ratio;
/* When the guest opens its first connection to the host. */
void kcboot_guest_called(void);
