#pragma once
#import <Foundation/Foundation.h>

/* One app out of all of 27.3.1 on Recovery's quick start, in the session of an ordinary user: full/in-recovery/README.md.
 * Makes the two disks for it once, out of the full system's, then gives this start its copies and sets the environment for start_app(). APP is the app's path in the full system. FIRST is the first version's folder. */
int quick_ready(NSString *first, NSString *app);
void quick_over(void);
