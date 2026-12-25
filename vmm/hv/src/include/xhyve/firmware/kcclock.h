#pragma once

#include <stddef.h>
#include <stdint.h>

struct kc_code { uint8_t *at; size_t size; uint64_t va; };

#define KC_TIME_ROOM 48

/*
 * For a build of the kernel that has PEGetUTCTimeOfDay() (GET) inside clock_initialize_calendar() (CALENDAR) too: there, the platform's driver
 * becomes a made-up one in ROOM (KC_TIME_ROOM unused bytes of the kernel's text, on a multiple of 8), which only knows getUTCTimeOfDay() and answers
 * SECS. Returns NULL, or why nothing was changed.
 */
const char *kc_time_inline(struct kc_code get, struct kc_code calendar, uint8_t *room, uint64_t room_va, uint32_t secs);
