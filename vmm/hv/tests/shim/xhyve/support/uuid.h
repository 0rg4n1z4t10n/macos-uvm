#pragma once
#include <stdint.h>
typedef uint8_t uuid_t[16];
#define uuid_s_ok 0
#define uuid_from_string(s, u, st) (*(st) = uuid_s_ok)
#define uuid_generate_random(u) ((void)(u))
