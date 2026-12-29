/* uvm-front SECONDS: who is in front, and which window counts as main and focused, twice a second. For the lab. */
#import <AppKit/AppKit.h>

typedef const struct __AXUIElement *AXUIElementRef;
typedef int32_t AXError;
extern AXUIElementRef AXUIElementCreateApplication(pid_t);
extern AXError AXUIElementCopyAttributeValue(AXUIElementRef, CFStringRef, CFTypeRef *);
extern CFTypeID AXUIElementGetTypeID(void);
extern CFDictionaryRef CGSessionCopyCurrentDictionary(void);

@interface NSWorkspace (Front)
@property (readonly, strong) NSRunningApplication *frontmostApplication, *menuBarOwningApplication;
@end
@interface NSRunningApplication (Front)
@property (readonly, copy) NSString *localizedName;
@end

static id
get(AXUIElementRef e, CFStringRef what)
{
	CFTypeRef v = NULL;
	AXError r = AXUIElementCopyAttributeValue(e, what, &v);
	return r ? [NSString stringWithFormat:@"error %d", r] : CFBridgingRelease(v);
}

static NSString *
title(id e)
{
	if (e == nil || CFGetTypeID((__bridge CFTypeRef)e) != AXUIElementGetTypeID())
		return [e description] ?: @"none";
	return [NSString stringWithFormat:@"\"%@\"", get((__bridge AXUIElementRef)e, (__bridge CFStringRef)@"AXTitle")];
}

int
main(int argc, char **argv)
{
	@autoreleasepool {
		NSString *last = nil;
		for (int i = 0; i < 2 * atoi(argc > 1 ? argv[1] : "1"); i++) {
			[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
			NSRunningApplication *f = NSWorkspace.sharedWorkspace.frontmostApplication;
			NSDictionary *s = CFBridgingRelease(CGSessionCopyCurrentDictionary());
			NSMutableString *o = [NSMutableString stringWithFormat:@"front %@ active %d, menu %@, login done %@ on console %@", f.localizedName, f.active,
			    NSWorkspace.sharedWorkspace.menuBarOwningApplication.localizedName, s[@"kCGSessionLoginDoneKey"], s[@"kCGSSessionOnConsoleKey"]];
			AXUIElementRef a = AXUIElementCreateApplication(f.processIdentifier);
			[o appendFormat:@"; frontmost %@, main %@, focused %@", get(a, (__bridge CFStringRef)@"AXFrontmost"), title(get(a, (__bridge CFStringRef)@"AXMainWindow")), title(get(a, (__bridge CFStringRef)@"AXFocusedWindow"))];
			id w = get(a, (__bridge CFStringRef)@"AXWindows");
			if ([w isKindOfClass:NSArray.class])
				for (id x in w)
					[o appendFormat:@" | %@ main %@ focused %@", title(x), get((__bridge AXUIElementRef)x, (__bridge CFStringRef)@"AXMain"), get((__bridge AXUIElementRef)x, (__bridge CFStringRef)@"AXFocused")];
			CFRelease(a);
			if (![o isEqual:last])
				printf("%.2f %s\n", CFAbsoluteTimeGetCurrent() + 978307200, o.UTF8String), fflush(stdout), last = o;
		}
	}
}
