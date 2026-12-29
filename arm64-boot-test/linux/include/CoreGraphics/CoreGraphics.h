#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>

typedef double CGFloat;
typedef struct { CGFloat x, y; } CGPoint;
typedef struct { CGFloat width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
static inline CGPoint CGPointMake(CGFloat x, CGFloat y) { return (CGPoint){x, y}; }
static inline CGSize CGSizeMake(CGFloat w, CGFloat h) { return (CGSize){w, h}; }
static inline CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return (CGRect){{x, y}, {w, h}}; }
static inline bool CGSizeEqualToSize(CGSize a, CGSize b) { return a.width == b.width && a.height == b.height; }
#pragma clang arc_cf_code_audited begin
FRAMEWORK const CGRect CGRectNull;
FRAMEWORK CGFloat CGRectGetMaxY(CGRect);
FRAMEWORK CGFloat CGRectGetMaxX(CGRect);
FRAMEWORK CGRect CGRectInset(CGRect, CGFloat dx, CGFloat dy);
FRAMEWORK CGFloat CGRectGetMidX(CGRect), CGRectGetMidY(CGRect);
FRAMEWORK int32_t CGDisplayHideCursor(uint32_t d);
FRAMEWORK bool CGRectIntersectsRect(CGRect, CGRect);
FRAMEWORK CGRect CGRectIntersection(CGRect a, CGRect b);
FRAMEWORK bool CGRectEqualToRect(CGRect, CGRect);
FRAMEWORK bool CGRectMakeWithDictionaryRepresentation(CFDictionaryRef, CGRect *);

typedef struct CGColor *CGColorRef;
typedef struct CGColorSpace *CGColorSpaceRef;
typedef struct CGContext *CGContextRef;
FRAMEWORK void CGContextRelease(CGContextRef), CGColorSpaceRelease(CGColorSpaceRef);
typedef struct CGImage *CGImageRef;
typedef uint32_t CGBitmapInfo;
enum { kCGImageAlphaPremultipliedLast = 1, kCGImageAlphaPremultipliedFirst = 2, kCGImageAlphaNoneSkipFirst = 6, kCGImageAlphaOnly = 7, kCGBitmapByteOrder32Little = 2 << 12, kCGImageAlphaNoneSkipLast = 5 };
FRAMEWORK CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);
FRAMEWORK CGContextRef CGBitmapContextCreate(void *, size_t width, size_t height, size_t bits, size_t row, CGColorSpaceRef, uint32_t info);
FRAMEWORK CGImageRef CGBitmapContextCreateImage(CGContextRef);
FRAMEWORK void CGContextDrawImage(CGContextRef, CGRect, CGImageRef);
FRAMEWORK size_t CGImageGetWidth(CGImageRef);
FRAMEWORK CGColorSpaceRef CGImageGetColorSpace(CGImageRef);
FRAMEWORK size_t CGImageGetHeight(CGImageRef);
FRAMEWORK CGImageRef CGImageRetain(CGImageRef);
FRAMEWORK void CGImageRelease(CGImageRef);
typedef struct CGDataProvider *CGDataProviderRef;
enum { kCGBitmapAlphaInfoMask = 0x1f, kCGBitmapByteOrderMask = 0x7000 };
FRAMEWORK size_t CGImageGetBytesPerRow(CGImageRef);
FRAMEWORK size_t CGImageGetBitsPerPixel(CGImageRef);
FRAMEWORK size_t CGImageGetBitsPerComponent(CGImageRef);
FRAMEWORK CGBitmapInfo CGImageGetBitmapInfo(CGImageRef);
FRAMEWORK CGDataProviderRef CGImageGetDataProvider(CGImageRef);
typedef const struct __CFData *CFDataRef;
FRAMEWORK const uint8_t *CFDataGetBytePtr(CFDataRef);
FRAMEWORK long CFDataGetLength(CFDataRef);
FRAMEWORK CFDataRef CGDataProviderCopyData(CGDataProviderRef);

typedef uint32_t CGDirectDisplayID;
FRAMEWORK CGDirectDisplayID CGMainDisplayID(void);
FRAMEWORK CGRect CGDisplayBounds(CGDirectDisplayID);
FRAMEWORK int32_t CGGetDisplayTransferByTable(CGDirectDisplayID, uint32_t room, float *red, float *green, float *blue, uint32_t *count);
FRAMEWORK uint32_t CGDisplayIsActive(CGDirectDisplayID);
FRAMEWORK uint32_t CGDisplayIsOnline(CGDirectDisplayID);
FRAMEWORK uint32_t CGDisplayIsAsleep(CGDirectDisplayID);
FRAMEWORK CFDictionaryRef CGSessionCopyCurrentDictionary(void) __attribute__((cf_returns_retained));

typedef uint32_t CGWindowID;
enum { kCGNullWindowID = 0 };
enum { kCGWindowListOptionAll = 0, kCGWindowListOptionOnScreenOnly = 1, kCGWindowListOptionIncludingWindow = 8, kCGWindowListExcludeDesktopElements = 16 };
enum { kCGWindowImageBoundsIgnoreFraming = 1, kCGWindowImageNominalResolution = 16 };
enum { kCGNormalWindowLevel = 0, kCGFloatingWindowLevel = 3, kCGMainMenuWindowLevel = 24, kCGStatusWindowLevel = 25, kCGPopUpMenuWindowLevel = 101 };
FRAMEWORK CFArrayRef CGWindowListCopyWindowInfo(uint32_t options, CGWindowID) __attribute__((cf_returns_retained));
FRAMEWORK const CFStringRef kCGWindowAlpha, kCGWindowBounds, kCGWindowLayer, kCGWindowName, kCGWindowNumber, kCGWindowOwnerName, kCGWindowOwnerPID;

typedef struct __CGEvent *CGEventRef;
typedef struct __CGEventSource *CGEventSourceRef;
typedef uint16_t CGKeyCode;
typedef uint32_t CGMouseButton;
typedef uint64_t CGEventFlags;
enum { kCGEventFlagMaskShift = 1 << 17, kCGEventFlagMaskControl = 1 << 18, kCGEventFlagMaskAlternate = 1 << 19, kCGEventFlagMaskCommand = 1 << 20 };
typedef enum : uint32_t {
    kCGEventLeftMouseDown = 1, kCGEventLeftMouseUp = 2, kCGEventRightMouseDown = 3, kCGEventRightMouseUp = 4, kCGEventMouseMoved = 5, kCGEventLeftMouseDragged = 6,
    kCGEventRightMouseDragged = 7, kCGEventOtherMouseDown = 25, kCGEventOtherMouseUp = 26, kCGEventOtherMouseDragged = 27
} CGEventType;
enum { kCGHIDEventTap = 0, kCGEventSourceStateHIDSystemState = 1, kCGMouseEventClickState = 1, kCGKeyboardEventAutorepeat = 8, kCGScrollEventUnitPixel = 0,
       kCGScrollWheelEventIsContinuous = 88, kCGScrollWheelEventScrollPhase = 99, kCGScrollWheelEventMomentumPhase = 123 };
typedef uint32_t CGEventField;
FRAMEWORK CGEventSourceRef CGEventSourceCreate(int32_t state);
FRAMEWORK CGEventRef CGEventCreateMouseEvent(CGEventSourceRef, CGEventType, CGPoint, CGMouseButton);
FRAMEWORK CGEventRef CGEventCreateKeyboardEvent(CGEventSourceRef, CGKeyCode, bool down);
FRAMEWORK CGEventRef CGEventCreateScrollWheelEvent(CGEventSourceRef, uint32_t unit, uint32_t wheels, int32_t wheel1, ...);
FRAMEWORK void CGEventSetFlags(CGEventRef, CGEventFlags);
FRAMEWORK void CGEventKeyboardSetUnicodeString(CGEventRef, unsigned long length, const uint16_t *text);
FRAMEWORK void CGEventSetIntegerValueField(CGEventRef, uint32_t field, int64_t);
FRAMEWORK void CGEventSetLocation(CGEventRef, CGPoint);
FRAMEWORK void CGEventPost(uint32_t tap, CGEventRef);
#pragma clang arc_cf_code_audited end
typedef struct CGDisplayMode *CGDisplayModeRef;
FRAMEWORK const CFStringRef kCGDisplayShowDuplicateLowResolutionModes;
FRAMEWORK CFArrayRef CGDisplayCopyAllDisplayModes(uint32_t d, CFDictionaryRef options);
FRAMEWORK size_t CGDisplayModeGetWidth(CGDisplayModeRef m), CGDisplayModeGetHeight(CGDisplayModeRef m), CGDisplayModeGetPixelWidth(CGDisplayModeRef m);
FRAMEWORK int32_t CGDisplaySetDisplayMode(uint32_t d, CGDisplayModeRef m, CFDictionaryRef options);
FRAMEWORK bool CGCursorIsVisible(void);
FRAMEWORK void *CGBitmapContextGetData(CGContextRef);
FRAMEWORK size_t CGBitmapContextGetBytesPerRow(CGContextRef);
FRAMEWORK bool CGRectContainsPoint(CGRect, CGPoint);
FRAMEWORK int CGWarpMouseCursorPosition(CGPoint);
FRAMEWORK CGRect CGRectOffset(CGRect, CGFloat, CGFloat);
FRAMEWORK void CGContextScaleCTM(CGContextRef, CGFloat, CGFloat);
FRAMEWORK void CGContextSetFillColorWithColor(CGContextRef, CGColorRef);
FRAMEWORK void CGContextFillRect(CGContextRef, CGRect);
FRAMEWORK CGPoint CGEventGetLocation(CGEventRef e);
FRAMEWORK CGEventRef CGEventCreate(CGEventSourceRef s);
FRAMEWORK void CGEventSetType(CGEventRef, CGEventType);
FRAMEWORK void CGEventSetDoubleValueField(CGEventRef, uint32_t field, double);
