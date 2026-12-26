#pragma once
#include <mach-o/loader.h>
#include <stdint.h>
extern uint8_t *getsectiondata(const struct mach_header_64 *, const char *, const char *, unsigned long *);
