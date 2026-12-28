// Lets macOS 11's Metal know that a shader may read the picture it's drawing on.
// macOS 11 asks each graphics card for this (isFramebufferReadSupported), Metal's common answer is no, and the file for the VM's card has no answer of its own. macOS 12's file has one.
// Without it the window server falls back on a way made for Intel Macs, which does nothing on Apple silicon: rounded window corners turn black.
// The file does answer another question (areProgrammableSamplePositionsSupported) with the same no that Metal gives anyway. That answer gets the name of the missing one, which the file already holds in a list of all questions, and becomes a yes: one pointer and one instruction.
// The file has to be signed again afterwards.
#include "corners.h"
#include <stdio.h>
#include <string.h>

static const char SPARE[] = "areProgrammableSamplePositionsSupported", MISSING[] = "isFramebufferReadSupported";
enum { ANSWER_NO = 0x52800000, ANSWER_YES = 0x52800020, RETURN = 0xD65F03C0, ARM64 = 0x0100000C, ARM64E = 2 };

typedef struct { uint8_t *data; uint64_t va, size; } part;

static uint32_t r32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t r64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static uint32_t big(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static bool no(char why[200], const char *text) { snprintf(why, 200, "%s", text); return false; }

static uint64_t string(part names, const char *text) {
    size_t n = strlen(text) + 1;
    for (uint64_t at = 0; at + n <= names.size; at++)
        if ((!at || !names.data[at - 1]) && !memcmp(names.data + at, text, n)) return names.va + at;
    return 0;
}

static uint8_t *pointer(part refs, uint64_t to) {
    for (uint64_t at = 0; at + 8 <= refs.size; at += 8)
        if (r32(refs.data + at) == to) return refs.data + at;
    return NULL;
}

bool corners(uint8_t *file, size_t size, char why[200]) {
    uint8_t *m = file;
    size_t length = size;
    if (size > 8 && big(file) == 0xCAFEBABE) {
        m = NULL;
        for (uint32_t i = 0; i < big(file + 4) && 8 + 20 * (size_t)(i + 1) <= size; i++) {
            const uint8_t *a = file + 8 + 20 * i;
            if (big(a) == ARM64 && (big(a + 4) & 0xFFFFFF) == ARM64E && big(a + 8) <= size && big(a + 12) <= size - big(a + 8)) m = file + big(a + 8), length = big(a + 12);
        }
        if (!m) return no(why, "no part for Apple silicon");
    }
    if (length < 32 || r32(m) != 0xFEEDFACF || r32(m + 4) != ARM64 || (r32(m + 8) & 0xFFFFFF) != ARM64E || r32(m + 20) > length - 32) return no(why, "not a file for Apple silicon");

    part names = {0}, refs = {0}, lists = {0}, text = {0};
    uint8_t *end = m + 32 + r32(m + 20);
    for (uint8_t *c = m + 32; c + 8 <= end; c += r32(c + 4)) {
        uint32_t n = r32(c + 4);
        if (n < 8 || n > (size_t)(end - c)) return no(why, "a load command that doesn't fit");
        if (r32(c) != 0x19) continue;
        for (uint8_t *s = c + 72; s + 80 <= c + n; s += 80) {
            part p = {m + r32(s + 48), r64(s + 32), r64(s + 40)};
            part *to = !strncmp((char *)s, "__objc_methname", 16) ? &names : !strncmp((char *)s, "__objc_selrefs", 16) ? &refs : !strncmp((char *)s, "__objc_methlist", 16) ? &lists : !strncmp((char *)s, "__text", 16) ? &text : NULL;
            if (!to) continue;
            if (to->data || r32(s + 48) > length || p.size > length - r32(s + 48)) return no(why, "a section that doesn't fit");
            *to = p;
        }
    }
    if (!names.data || !refs.data || !lists.data || !text.data) return no(why, "a section is missing");

    uint64_t missing = string(names, MISSING), old = string(names, SPARE), code = 0;
    if (!missing || !old) return no(why, "one of the two names isn't there");
    if (pointer(refs, missing)) return no(why, "it has an answer of its own");
    uint8_t *name = pointer(refs, old);
    if (!name) return no(why, "the spare answer isn't there");
    uint64_t spare = refs.va + (uint64_t)(name - refs.data);
    for (int round = 0; round < 2; round++) {
        int hits = 0;
        for (uint64_t at = 0; at + 8 <= lists.size;) {
            uint32_t flags = r32(lists.data + at), n = r32(lists.data + at + 4);
            if (!flags && !n) { at += 8; continue; }
            if (flags != 0x8000000C || n > (lists.size - at - 8) / 12) return no(why, "a list of methods in another form");
            for (uint32_t i = 0; i < n; i++) {
                uint64_t p = at + 8 + 12 * (uint64_t)i, here = lists.va + p;
                uint64_t called = here + (uint64_t)(int64_t)(int32_t)r32(lists.data + p), does = here + 8 + (uint64_t)(int64_t)(int32_t)r32(lists.data + p + 8);
                if (round ? does == code : called == spare) hits++, code = does;
            }
            at = (at + 8 + 12 * (uint64_t)n + 7) & ~7ull;
        }
        if (hits != 1) return no(why, round ? "the spare answer's code has two users" : "the spare answer isn't given once");
    }
    if (code < text.va || code + 8 > text.va + text.size) return no(why, "the spare answer's code is elsewhere");
    uint8_t *does = text.data + (code - text.va);
    if (r32(does) != ANSWER_NO || r32(does + 4) != RETURN) return no(why, "the spare answer isn't a plain no");

    memcpy(name, &(uint32_t){(uint32_t)missing}, 4);
    memcpy(does, &(uint32_t){ANSWER_YES}, 4);
    snprintf(why, 200, "one pointer and one instruction changed");
    return true;
}
