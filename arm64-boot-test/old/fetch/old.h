#pragma once
#import <Foundation/Foundation.h>

/* macOS 11's releases that this program can start. */
bool old_known(NSString *version);
int old_fetch(NSString *version); /* as fetch_all */
int old_fetch_base(NSString *version); /* as fetch_base, and what programs need for the graphics card */
NSArray<NSString *> *old_full_files(void); /* what goes onto the system disk beyond recovery, by its path there and in the folder "full" */
