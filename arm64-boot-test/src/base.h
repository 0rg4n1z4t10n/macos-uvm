#pragma once
#include "fetch.h"

/* Fetches Apple's recovery system for virtual machines if it isn't there, and makes base.img from it: one HFS+ volume with our first
 * process, plus base-trust.raw and base-volume.txt. HELPERS holds uvm-init, uvm-net, uvm-base-key and hostfs. */
int base_prepare(NSString *helpers);
/* The path of a file in this program's folder. */
NSString *beside(NSString *name);
/* Runs a program to its end, optionally returning what it printed. */
int run_tool(NSArray<NSString *> *args, NSString **output);
