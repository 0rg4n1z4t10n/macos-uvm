#pragma once
#include "fetch.h"

/* Fetches Apple's recovery system for virtual machines if it isn't there, and makes base.img from it: one HFS+ volume with our first
 * process, plus base-trust.raw and base-volume.txt. HELPERS holds uvm-init, uvm-net, uvm-base-key and hostfs. */
int base_prepare(NSString *helpers);
/* Makes these layers, with which a VM of this base runs Safari: /System/Cryptexes/App/System/Applications/Safari.app. */
#define SAFARI_DISKS @[@"libraries.img", @"system.img", @"safari.img", @"fonts.img", @"frameworks.img", @"privateframeworks.img"]
int safari_prepare(NSString *helpers);
int rosetta_parts(NSString *helpers);
void rosetta_clean(void);
/* Writes DISK.trust with all programs in a folder. Returns their number. */
int trust_all(NSArray<NSString *> *places, NSString *disk);
int make_layer_image(NSString *name, NSString *about, NSString *spec, NSString *helpers);
/* Whether these files, seen from outside, and what else counts are as they were when remember was last called with this name: size, date and number of each, nothing is read. */
bool as_before(NSString *name, NSArray<NSString *> *files, NSString *more);
void remember(NSString *name, NSArray<NSString *> *files, NSString *more);
/* This program's own file. Any new version of it makes anew what it makes. */
NSString *own_file(void);
/* Closes Apple's disk images and deletes temporary files that a start ended by force has left. */
void base_clean(void);
/* A place in the temporary folder for this program alone. */
NSString *temporary(NSString *name);
/* What apps the version's recovery holds: kind ("app", "own screen", "part"), name, folder, program. Empty before its files are here. */
NSArray<NSArray<NSString *> *> *base_apps(NSString *helpers);
/* A disk with recovery's own screens, such as its list of utilities, and where one of them is then, or nil for other programs. */
int screens_prepare(NSString *helpers);
NSString *screens_place(NSString *path);
/* A new folder, path at most 32 bytes, for a VM's sockets. */
#define NEW_FOLDER 80
bool new_folder(char *path); /* room for NEW_FOLDER letters */
/* The path of a file in this program's folder. */
NSString *beside(NSString *name);
/* Runs a program to its end, optionally returning what it printed. */
int run_tool(NSArray<NSString *> *args, NSString **output);
/* An app folder of that name in the cache with a copy of uvm-start, since the Dock takes a program's name from there. The path of the copy. */
NSString *folder_for(NSString *app);
bool base_keeps_rules(void);
