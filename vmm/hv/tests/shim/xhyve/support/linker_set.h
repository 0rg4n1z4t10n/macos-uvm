#pragma once
/* The real one is for Mach-O; the tests find a device by its symbol. */
#define DATA_SET(set, sym) const void *test_##sym = &(sym)
