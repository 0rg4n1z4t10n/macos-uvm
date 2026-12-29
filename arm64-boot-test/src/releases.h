#pragma once
#import <Foundation/Foundation.h>

/* Every release of macOS for these VMs that could be found, the newest first, from releases.json: "version", "build", "arch", for a second build of one version a "name" ("15.1-24B2083"), and for "recovery" and "full"
 * where Apple has it: "from" ("image", a restore image; "update", a whole update; "none" with a "why"), "address" on Apple's download server, "bytes" to download. */
NSArray<NSDictionary *> *releases_all(void);
NSString *release_name(NSDictionary *release);
NSDictionary *release_named(NSString *name); /* by its name or its build */
/* "10.15" for 10.x, else the first number. */
NSString *release_major(NSDictionary *release);
/* Why this program can't start it, or nil. */
NSString *release_lacks(NSDictionary *release, bool full);
/* From words of a person: "all", "newest" (the newest of each major release that can be started), a major release ("15"), or one release or build. nil if a word is none of these. */
NSArray<NSDictionary *> *releases_picked(NSArray<NSString *> *words, bool full, NSString **bad);
/* First the oldest and the newest of each major release, the newest major release first, then the others. */
NSArray<NSDictionary *> *releases_in_turn(NSArray<NSDictionary *> *picked);
/* GB (of 10^9 bytes) that it downloads, and that lie on the disk at most while it's tested. */
double release_download(NSDictionary *release, bool full);
double release_disk(NSDictionary *release, bool full);
double release_minutes(bool full); /* about, without the download */
