#pragma once
#include "loader.h"
#import <Foundation/Foundation.h>

NSString *cache_dir(void);
/* Leaves kernel.raw, devicetree.raw, ramdisk.raw and trustcache.raw in the cache folder; url_text may be nil. */
int fetch_all(NSString *url_text);
blob map_file(NSString *name);
