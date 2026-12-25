#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* What the start needs to know about the memory that ready_map() gives back. */
struct ready {
	uint64_t gpa, size, header, clock_later;
};

bool ready_map(const char *path, const char *key, uint8_t *guest, uint64_t limit, struct ready *out);
uint64_t ready_own(uint8_t *guest, const struct ready *what);
void ready_save(const char *path, const char *key, const uint8_t *guest, const struct ready *what);
