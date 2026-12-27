#pragma once
#include "loader.h"
#import <Foundation/Foundation.h>

NSString *cache_dir(void);
/* Takes the parts from another folder. */
void use_folder(NSString *path);
NSString *in_cache(NSString *name);
/* Leaves kernel.raw, devicetree.raw, ramdisk.raw and trustcache.raw in the cache folder; url_text may be nil. */
int fetch_all(NSString *url_text);
/* Leaves base.dmg (or base.dmg.aea), Apple's recovery system, and base-trustcache.raw there. */
int fetch_base(void);
/* Leaves safari.dmg, system.dmg (or system.dmg.aea) with the full system's libraries, and their trust caches there. */
int fetch_safari(void);
/* From Apple's download server since this program started. */
uint64_t fetched_bytes(void);
int fetch_list(void);
/* Leaves one small part of the build manifest there under another name. */
int fetch_part(NSString *part, NSString *name);
/* A file of that folder, or any by its full path. */
blob map_file(NSString *name);
bool other_macos(const char *version); /* from here on all is about this version's recovery, in a folder of its own */
