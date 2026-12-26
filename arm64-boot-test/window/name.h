#pragma once
#include <stdbool.h>
#include <string.h>

/* An app's name comes from the guest and becomes a folder's name on the Mac: nothing that leads elsewhere, hides or can't be read. */
static inline bool plain_name(const char *s) {
    size_t n = s ? strlen(s) : 0;
    if (!n || n > 100 || *s == '.' || *s == ' ' || *s == '-') return false;
    for (size_t i = 0; i < n; i++) if ((unsigned char)s[i] < 32 || s[i] == '/' || s[i] == ':' || s[i] == '\\' || s[i] == 127) return false;
    return true;
}
