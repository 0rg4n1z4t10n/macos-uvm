#pragma once
#include <stdbool.h>

/* To be called every few seconds: keeps this Mac from going to sleep by itself, with display its display too, and tells of what it can't prevent. false lets go of it. */
void keep_awake(bool on, bool display);
