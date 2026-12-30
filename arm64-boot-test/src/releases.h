#pragma once
#import <Foundation/Foundation.h>

/* Every release of macOS for these VMs that could be found, the newest first, from releases.json: "version", "build", "arch", for a second build of one version a "name" ("15.1-24B2083"), and for "recovery" and "full"
 * where Apple has it: "from" ("image", a restore image; "update", a whole update; "none" with a "why"), "address" on Apple's download server, "bytes" to download. */
NSArray<NSDictionary *> *releases_all(void);
NSString *release_name(NSDictionary *release);
NSDictionary *release_named(NSString *name); /* by its name or its build */
/* "10.15" for 10.x, else the first number. */
NSString *release_major(NSDictionary *release);
bool release_is_intel(NSDictionary *release);
/* The release whose graphics drivers a start of macOS 11's Recovery uses: 11.4 for 11.0.1 to 11.3.1, which have none for a VM, and from 11.4 on its own full system's, which its Recovery lacks. nil: none are used,
 * and the guest's processors draw. OLD_GRAPHICS=off or SCREEN=plain turns them off, and OLD_GRAPHICS=on uses them in a release that hasn't passed the tests with them yet. */
NSString *release_drivers(NSDictionary *release);
bool release_drivers_tried(NSDictionary *release);
/* The folder of its files in the app's own, "" for the first version. With graphics drivers it's one of its own in there, so that a start without them has nothing of another system. */
NSString *release_folder(NSDictionary *release);
/* Why it can't be tested by itself (full/tests.m), or nil. */
NSString *release_lacks(NSDictionary *release, bool full);
/* Why it can't be opened, or nil. */
NSString *release_unopened(NSDictionary *release, bool full);
/* The folder with what starts and tests Intel versions (intel-guests/pack.sh), and the file with the two values of an Intel Mac's SMC that they need, which its owner brings. nil if not there. */
NSString *intel_tools(void);
NSString *intel_keys(void);
/* From words of a person: "all", "newest" (the newest of each major release that can be started), a major release ("15"), or one release or build. nil if a word is none of these. */
NSArray<NSDictionary *> *releases_picked(NSArray<NSString *> *words, bool full, NSString **bad);
/* First the oldest and the newest of each major release, the newest major release first, then the others. */
NSArray<NSDictionary *> *releases_in_turn(NSArray<NSDictionary *> *picked);
/* GB (of 10^9 bytes) that it downloads, and that lie on the disk at most while it's tested. A full system is made in more room where there is some (full/full.m). */
double release_download(NSDictionary *release, bool full);
double release_disk(NSDictionary *release, bool full);
double release_minutes(NSDictionary *release, bool full); /* about, without the download */

/* A line of steps.jsonl (full/tests.m) that ends a version untested for a passing reason, such as a disk that was too full: Go On tries it again. */
bool part_skipped(NSDictionary *line);
/* How many versions a folder's last run left untested that way. */
int parts_skipped(NSString *folder);
