#pragma once

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

int bootrom_init(const char *bootrom_path);
const char *bootrom(void);
uint64_t bootrom_load(void);
bool bootrom_contains_gpa(uint64_t gpa);
void *bootrom_gpa2hva(uint64_t gpa, size_t len);
void *bootrom_alloc(size_t size);
