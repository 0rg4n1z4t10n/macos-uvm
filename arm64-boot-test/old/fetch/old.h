#pragma once
#import <Foundation/Foundation.h>

/* macOS 11's releases that this program can start. */
bool old_known(NSString *version);
bool old_plain_screen(NSString *version); /* its programs can't use the graphics card, so the guest's processors draw */
int old_fetch(NSString *version); /* as fetch_all */
int old_fetch_base(NSString *version); /* as fetch_base */
NSArray<NSString *> *old_full_files(void); /* what goes onto the system disk beyond recovery, by its path there and in the folder "full" */
