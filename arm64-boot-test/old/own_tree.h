#pragma once
#include "../src/dt.h"

/* A device tree for a virtual Mac, made here: for macOS versions whose restore image has none. boot_place fills in the memory, the processors' clock and the devices' places. */
dt_node *own_tree(int cpus);
