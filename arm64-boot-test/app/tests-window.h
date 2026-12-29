#pragma once
#import <AppKit/AppKit.h>

/* The window in which somebody picks the versions for the tests that run by themselves (full/tests.h), starts them, stops them, goes on, and gets the results. */
@interface TestsWindow : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate>
/* FOLDER is where a run keeps what it finds. START gets the arguments for uvm-boot-test, STOP ends the run. */
- (instancetype)initWithFolder:(NSString *)folder start:(void (^)(NSArray<NSString *> *arguments))start stop:(void (^)(void))stop;
- (void)show;
/* What the run does now, or nil when none runs. */
- (void)runs:(NSString *)doing;
- (void)openAll; /* the groups, for a picture */
@property (readonly) NSWindow *window;
@end
