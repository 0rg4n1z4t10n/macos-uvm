#pragma once
#include "fetch.h"

/* Fetches Apple's recovery system for virtual machines if it isn't there, and makes base.img from it: one HFS+ volume with our first
 * process, plus base-trust.raw and base-volume.txt. HELPERS holds uvm-init, uvm-net, uvm-base-key and hostfs. */
int base_prepare(NSString *helpers);
/* Closes Apple's disk images and deletes temporary files that a start ended by force has left. */
void base_clean(void);
/* A new folder, path at most 32 bytes, for a VM's sockets. */
bool new_folder(char *path);
/* The path of a file in this program's folder. */
NSString *beside(NSString *name);
/* Runs a program to its end, optionally returning what it printed. */
int run_tool(NSArray<NSString *> *args, NSString **output);
