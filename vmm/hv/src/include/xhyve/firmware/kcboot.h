#pragma once

#include <stdint.h>

int kcboot_init(char *kc, char *uuid, char *cmdline);
uint64_t kcboot(void);
