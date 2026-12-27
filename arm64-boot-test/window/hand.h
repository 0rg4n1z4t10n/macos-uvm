/* Whether a line from the Mac's side is something that a person did. The pointer also moves when a window opens under it, and the Mac's side lets go of keys that nobody pressed when its window loses the
 * keyboard. Whoever holds a key or a button has pressed it first. */
#pragma once
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#define MOUSE_MOVED 5

static inline bool by_hand(const char *line) {
    static const char *const words[] = {"mouse ", "scroll ", "key ", "choose ", "dockdo ", "quit"};
    int kind, down;
    for (size_t i = 0; i < sizeof words / sizeof *words; i++) {
        if (strncmp(line, words[i], strlen(words[i]))) continue;
        if (sscanf(line, "mouse %d", &kind) == 1) return kind != MOUSE_MOVED;
        if (sscanf(line, "key %d %d", &kind, &down) == 2) return down != 0;
        return true;
    }
    return false;
}
