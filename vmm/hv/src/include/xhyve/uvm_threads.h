#pragma once
#include <stddef.h>
#include <stdint.h>

void uvm_threads_kernel(const uint8_t *mh, const uint8_t *file, size_t size);
void uvm_threads_say(uint64_t cr3);
