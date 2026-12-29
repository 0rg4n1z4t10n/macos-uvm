#pragma once
#import <Foundation/Foundation.h>

/* Goes through versions by itself: gets each, starts it, tests each of its apps with uvm-apps inside, and deletes what it brought. PARTS are "recovery:VERSION" and "full:VERSION". All that it finds stands in FOLDER
 * at once (steps.jsonl), so a run that was stopped goes on where it was. FOLDER/report.md and the zip beside it are made anew after each part. Status: 0 through, 3 stopped. */
int tests_run(NSString *folder, NSArray<NSString *> *parts);
/* The report alone, from what FOLDER holds. */
int tests_report(NSString *folder);
