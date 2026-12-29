#pragma once
#include <stdbool.h>

/* The time in front of each line of a log: the wall clock, and the milliseconds since the click that asked for it, whole seconds after a thousand of them.
 *     22:20:53.123 +   412 ms | text
 * UVM_CLICK is that click, in milliseconds since 1970; without it the count is from this program's start. */
#define STAMP_LENGTH 26
double wall_ms(void);
double click_ms(void);
void set_click(double at);
/* When this process was made, before its first instruction. */
double born_ms(void);
/* Writes the time of AT in STAMP_LENGTH characters and a 0. */
void stamp(char *to, double at);
bool has_stamp(const char *line);
/* From now on all that this program prints with stdio has it. Lines that have one already keep it. */
void stamp_output(void);
/* One line to a file, whatever stdio is doing. */
void mark_at(int fd, double at, const char *text);
