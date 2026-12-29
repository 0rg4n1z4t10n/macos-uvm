#pragma once
#include <stddef.h>
#include <stdint.h>

/* What a kernel of macOS 13 or early 14 needs changed to start all of macOS in a VM without a settings store (docs/apple-silicon/full-macos.md): "ADDRESS:WORD,..." for UVM_WORDS, or "" if nothing. TO holds
 * at least 64 characters. */
void full_words(const uint8_t *kernel, size_t n, char *to, size_t room);
