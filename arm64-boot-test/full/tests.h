#pragma once
#import <Foundation/Foundation.h>

/* Goes through versions by itself: gets each, starts it, tests each of its apps with uvm-apps inside, and deletes what it brought. PARTS are "recovery:VERSION" and "full:VERSION". All that it finds stands in FOLDER
 * at once (steps.jsonl), so a run that was stopped goes on where it was, without PARTS with its own. A FRESH one begins anew and compares itself with the last. FOLDER/report.md and the zip beside it are made anew after each part. Status: 0 through, 3 stopped. */
int tests_run(NSString *folder, NSArray<NSString *> *parts, bool fresh);
/* The parts for words of a person, "recovery", "full" or "both" first, then as in releases_picked: Recoveries first, then full systems. nil if a word isn't known. */
NSArray<NSString *> *tests_parts(NSArray<NSString *> *words);
/* Says what these parts download, the most room they take at one time, and about how long they run. */
void tests_plan(NSArray<NSString *> *parts);
/* The report alone, from what FOLDER holds. */
int tests_report(NSString *folder);
