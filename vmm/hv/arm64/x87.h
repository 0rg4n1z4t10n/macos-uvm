#pragma once
#include <stdbool.h>
#include <stdint.h>
struct x86_state;
/* D9 WHICH: f2xm1, fyl2x, fptan, fpatan, fyl2xp1, fsincos, fsin or fcos. False for any other. */
bool x87_function(struct x86_state *s, uint8_t which);
