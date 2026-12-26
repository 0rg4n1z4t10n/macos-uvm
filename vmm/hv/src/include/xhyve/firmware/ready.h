#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* What the start needs to know about the memory that ready_map() gives back. */
struct ready {
	uint64_t gpa, size, header, clock_later, cache_check, commands_first;
};

#define READY_KEEP 4

/* The file for UVM_VMM_READY=SETTING: 1 beside the collection KC, DIR/ in DIR, named by the key's hash; any other value is the file. */
bool ready_path(const char *setting, const char *kc, const char *key, char *out, size_t size);
bool ready_map(const char *path, const char *key, uint8_t *guest, uint64_t limit, struct ready *out);
void ready_save(const char *path, const char *key, const uint8_t *guest, const struct ready *what);
