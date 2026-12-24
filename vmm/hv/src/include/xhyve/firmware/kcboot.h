#pragma once

#include <stdint.h>

int kcboot_init(char *kc, char *uuid, char *cmdline);
uint64_t kcboot(void);
/* When the guest opens its first connection to the host. */
void kcboot_guest_called(void);
