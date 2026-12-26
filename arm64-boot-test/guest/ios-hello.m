/* A program for iOS with one window and a few words, to see what such programs need in the guest (docs/apple-silicon/window-tests.md). Built without the SDK of iOS, so it asks for
 * UIKit by name. */
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <stdio.h>
#define S(o, s) ((id (*)(id, SEL))objc_msgSend)((id)(o), sel_registerName(s))
#define S1(o, s, a) ((id (*)(id, SEL, id))objc_msgSend)((id)(o), sel_registerName(s), (id)(a))
#define C(n) NSClassFromString(@n)
typedef struct { double x, y, w, h; } R;
@interface Hello : NSObject
@property (strong) id window;
@end
@implementation Hello
- (BOOL)application:(id)a didFinishLaunchingWithOptions:(id)o {
    printf("launched\n"); fflush(stdout);
    id w = ((id (*)(id, SEL, R))objc_msgSend)(S(C("UIWindow"), "alloc"), sel_registerName("initWithFrame:"), (R){0, 0, 600, 500});
    id c = S(C("UIViewController"), "new"), v = S(c, "view");
    S1(v, "setBackgroundColor:", S(C("UIColor"), "systemTealColor"));
    id l = ((id (*)(id, SEL, R))objc_msgSend)(S(C("UILabel"), "alloc"), sel_registerName("initWithFrame:"), (R){40, 80, 500, 60});
    S1(l, "setText:", @"UIKit in the VM");
    S1(l, "setFont:", ((id (*)(id, SEL, double))objc_msgSend)((id)C("UIFont"), sel_registerName("boldSystemFontOfSize:"), 40));
    S1(v, "addSubview:", l);
    S1(w, "setRootViewController:", c);
    S(w, "makeKeyAndVisible");
    self.window = w;
    return YES;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        void *u = dlopen("/System/Library/Frameworks/UIKit.framework/UIKit", RTLD_NOW);
        int (*run)(int, char **, id, id) = u ? dlsym(u, "UIApplicationMain") : NULL;
        if (!run) return puts(dlerror()), 1;
        return run(argc, argv, nil, @"Hello");
    }
}
