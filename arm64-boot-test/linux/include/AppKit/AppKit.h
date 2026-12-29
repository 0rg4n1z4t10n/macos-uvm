#pragma once
#import <Foundation/Foundation.h>

@class CALayer, NSApplication, NSBitmapImageRep, NSColor, NSCursor, NSEvent, NSFont, NSView, NSWindow;

FRAMEWORK void NSRectFill(NSRect);
typedef NSUInteger NSEventModifierFlags;
enum : NSUInteger { NSEventModifierFlagShift = 1 << 17, NSEventModifierFlagControl = 1 << 18, NSEventModifierFlagOption = 1 << 19, NSEventModifierFlagCommand = 1 << 20 };
enum { NSEventTypeLeftMouseDown = 1, NSEventTypeRightMouseDown = 3, NSEventTypeKeyDown = 10, NSEventTypeScrollWheel = 22 };
enum { NSEventMaskLeftMouseDown = 1 << 1, NSEventMaskKeyDown = 1 << 10, NSEventMaskKeyUp = 1 << 11, NSEventMaskScrollWheel = 1 << 22 };
enum { NSTrackingMouseEnteredAndExited = 1, NSTrackingMouseMoved = 2, NSTrackingActiveAlways = 0x80, NSTrackingInVisibleRect = 0x200 };
enum { NSWindowStyleMaskBorderless = 0, NSWindowStyleMaskTitled = 1, NSWindowStyleMaskClosable = 2, NSWindowStyleMaskMiniaturizable = 4, NSWindowStyleMaskResizable = 8, NSWindowStyleMaskFullScreen = 1 << 14 };
enum { NSWindowCollectionBehaviorFullScreenPrimary = 1 << 7, NSWindowCollectionBehaviorDefault = 0, NSWindowCollectionBehaviorMoveToActiveSpace = 2, NSWindowCollectionBehaviorFullScreenAuxiliary = 256 };
enum { NSCriticalRequest = 0 };
enum { NSBackingStoreBuffered = 2, NSWindowBelow = -1, NSWindowAbove = 1 };
enum { NSNormalWindowLevel = kCGNormalWindowLevel, NSFloatingWindowLevel = kCGFloatingWindowLevel, NSPopUpMenuWindowLevel = kCGPopUpMenuWindowLevel };
typedef enum : NSInteger { NSApplicationActivationPolicyRegular = 0, NSApplicationActivationPolicyAccessory = 1, NSApplicationActivationPolicyProhibited } NSApplicationActivationPolicy;
typedef enum : NSUInteger { NSTerminateCancel = 0, NSTerminateNow = 1 } NSApplicationTerminateReply;
enum { NSModalResponseOK = 1, NSLineBorder = 1, NSProgressIndicatorStyleSpinning = 1, NSControlSizeSmall = 1 };
enum { NSUserInterfaceLayoutOrientationVertical = 1, NSLayoutConstraintOrientationHorizontal = 0, NSLayoutAttributeTop = 3, NSLayoutAttributeLeading = 5, NSStackViewGravityLeading = 1, NSStackViewGravityTrailing = 3, NSStackViewDistributionFill = 0 };
FRAMEWORK const CGFloat NSFontWeightRegular;
enum { NSBitmapImageFileTypeJPEG = 3, NSBitmapImageFileTypePNG = 4 };
FRAMEWORK NSString *const NSDeviceRGBColorSpace, *const NSImageCompressionFactor;

@interface NSResponder : NSObject
@end

@class NSImage;
@interface NSWorkspace : NSObject
@property (readonly, strong) NSNotificationCenter *notificationCenter;
@property (class, readonly, strong) NSWorkspace *sharedWorkspace;
- (NSImage *)iconForFile:(NSString *)f;
- (BOOL)openURL:(NSURL *)u;
- (BOOL)setIcon:(NSImage *)i forFile:(NSString *)f options:(NSUInteger)o;
- (NSImage *)iconForFileType:(NSString *)t;
@end
@interface NSImage : NSObject
+ (NSImage *)imageWithSystemSymbolName:(NSString *)n accessibilityDescription:(NSString *)d;
+ (NSImage *)imageWithSize:(NSSize)s flipped:(BOOL)f drawingHandler:(BOOL (^)(NSRect r))h;
@property NSSize size;
- (CGImageRef)CGImageForProposedRect:(NSRect *)r context:(id)c hints:(NSDictionary *)h;
- (instancetype)initWithCGImage:(CGImageRef)i size:(NSSize)s;
- (instancetype)initWithData:(NSData *)d;
- (instancetype)initWithContentsOfFile:(NSString *)p;
@property (readonly, copy) NSData *TIFFRepresentation;
- (instancetype)initWithSize:(NSSize)s;
@end
@interface NSCursor : NSObject
- (void)set;
@property (class, readonly, strong) NSCursor *currentSystemCursor;
@property (readonly, strong) NSImage *image;
@property (readonly) NSPoint hotSpot;
- (instancetype)initWithImage:(NSImage *)i hotSpot:(NSPoint)p;
@end

@interface NSEvent : NSObject
+ (NSEvent *)mouseEventWithType:(NSUInteger)t location:(NSPoint)p modifierFlags:(NSUInteger)f timestamp:(double)at windowNumber:(NSInteger)w context:(id)c eventNumber:(NSInteger)n clickCount:(NSInteger)k pressure:(float)q;
+ (NSEvent *)keyEventWithType:(NSUInteger)t location:(NSPoint)p modifierFlags:(NSUInteger)m timestamp:(double)s windowNumber:(NSInteger)w context:(id)c characters:(NSString *)k charactersIgnoringModifiers:(NSString *)u isARepeat:(BOOL)a keyCode:(unsigned short)code;
@property (readonly, copy) NSString *charactersIgnoringModifiers;
@property (class, readonly) NSPoint mouseLocation;
@property (class, readonly) NSUInteger pressedMouseButtons;
@property (readonly) NSUInteger type;
@property (readonly) NSEventModifierFlags modifierFlags;
@property (readonly) NSInteger buttonNumber, clickCount;
@property (readonly) NSPoint locationInWindow;
@property (readonly) CGFloat scrollingDeltaX, scrollingDeltaY;
@property (readonly) NSUInteger phase, momentumPhase;
@property (class, readonly, getter=isSwipeTrackingFromScrollEventsEnabled) BOOL swipeTrackingFromScrollEventsEnabled;
@property (readonly) BOOL hasPreciseScrollingDeltas;
@property (readonly, getter=isARepeat) BOOL ARepeat;
@property (readonly) unsigned short keyCode;
@property (readonly, copy) NSString *characters;
+ (id)addLocalMonitorForEventsMatchingMask:(unsigned long long)m handler:(NSEvent *(^)(NSEvent *))h;
@end

@interface NSLayoutConstraint : NSObject
@property (getter=isActive) BOOL active;
@end
@interface NSLayoutDimension : NSObject
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)a constant:(CGFloat)c;
@end

@interface NSTrackingArea : NSObject
- (instancetype)initWithRect:(NSRect)r options:(NSUInteger)o owner:(id)w userInfo:(NSDictionary *)i;
@end

@class NSEvent;
@interface NSView : NSResponder
- (void)mouseDown:(NSEvent *)e;
@property (copy) NSString *toolTip;
@property (getter=isHidden) BOOL hidden;
@property NSRect frame;
@property (readonly) NSRect bounds;
@property (strong) CALayer *layer;
@property BOOL wantsLayer;
@property (readonly) NSWindow *window;
@property (readonly, assign) NSView *superview;
- (void)removeFromSuperview;
@property (readonly, copy) NSArray<NSTrackingArea *> *trackingAreas;
- (instancetype)initWithFrame:(NSRect)r;
- (void)addSubview:(NSView *)v;
- (void)setFrameSize:(NSSize)s;
- (NSPoint)convertPoint:(NSPoint)p fromView:(NSView *)v;
- (BOOL)performKeyEquivalent:(NSEvent *)e;
- (NSRect)convertRect:(NSRect)r toView:(NSView *)v;
- (void)addTrackingArea:(NSTrackingArea *)a;
- (void)removeTrackingArea:(NSTrackingArea *)a;
- (void)updateTrackingAreas;
- (void)resetCursorRects;
- (void)addCursorRect:(NSRect)r cursor:(NSCursor *)c;
- (void)drawRect:(NSRect)r;
@property (readonly, strong) NSLayoutDimension *widthAnchor, *heightAnchor;
- (void)setContentCompressionResistancePriority:(float)p forOrientation:(NSInteger)o;
- (NSBitmapImageRep *)bitmapImageRepForCachingDisplayInRect:(NSRect)r;
- (void)cacheDisplayInRect:(NSRect)r toBitmapImageRep:(NSBitmapImageRep *)b;
@end
@interface NSControl : NSView
@property (copy) NSString *stringValue;
@property (getter=isEnabled) BOOL enabled;
@property (strong) NSFont *font;
@property (weak) id target;
@property SEL action;
@property NSInteger tag;
@end
@interface NSTextField : NSControl
@property (copy) NSString *placeholderString;
@property (copy) NSColor *textColor;
@property (getter=isSelectable) BOOL selectable;
+ (instancetype)labelWithString:(NSString *)s;
+ (instancetype)wrappingLabelWithString:(NSString *)s;
@end

@class NSMenu;
enum { NSControlStateValueMixed = -1, NSControlStateValueOff = 0, NSControlStateValueOn = 1 };
@interface NSMenuItem : NSObject
@property (readonly, weak) NSMenu *menu;
@property (weak) id target;
@property SEL action;
@property NSInteger tag, state;
@property (strong) NSMenu *submenu;
@property (copy) NSString *title, *keyEquivalent;
@property NSUInteger keyEquivalentModifierMask;
@property (getter=isEnabled) BOOL enabled;
@property (getter=isAlternate) BOOL alternate;
@property (readonly, getter=isSeparatorItem) BOOL separatorItem;
@property (strong) id representedObject;
+ (NSMenuItem *)separatorItem;
- (instancetype)initWithTitle:(NSString *)t action:(SEL)a keyEquivalent:(NSString *)k;
@end
@protocol NSMenuDelegate <NSObject>
@optional
- (void)menuWillOpen:(NSMenu *)m;
@end
@interface NSMenu : NSObject
@property (copy) NSArray<NSMenuItem *> *itemArray;
- (NSMenuItem *)itemWithTitle:(NSString *)t;
- (void)performActionForItemAtIndex:(NSInteger)i;
@property (copy) NSString *title;
@property (weak) id<NSMenuDelegate> delegate;
@property (weak) NSMenu *supermenu;
@property BOOL autoenablesItems;
@property (readonly) NSInteger numberOfItems;
- (void)addItem:(NSMenuItem *)i;
- (NSMenuItem *)itemAtIndex:(NSInteger)i;
- (void)removeAllItems;
- (instancetype)initWithTitle:(NSString *)t;
- (NSMenuItem *)addItemWithTitle:(NSString *)t action:(SEL)a keyEquivalent:(NSString *)k;
- (void)cancelTrackingWithoutAnimation;
- (BOOL)popUpMenuPositioningItem:(NSMenuItem *)i atLocation:(NSPoint)p inView:(NSView *)v;
@end
@interface NSButton : NSControl
@property (copy) NSString *keyEquivalent, *title;
@property (strong) NSImage *image;
+ (instancetype)buttonWithTitle:(NSString *)t target:(id)o action:(SEL)a;
+ (instancetype)checkboxWithTitle:(NSString *)t target:(id)o action:(SEL)a;
@property NSInteger state;
@property BOOL allowsMixedState;
@end
@interface NSPopUpButton : NSButton
@property (strong) NSMenu *menu;
- (instancetype)initWithFrame:(NSRect)r pullsDown:(BOOL)p;
- (void)addItemWithTitle:(NSString *)t;
@property (readonly) NSInteger indexOfSelectedItem;
- (void)selectItemAtIndex:(NSInteger)i;
@end
enum { NSSegmentSwitchTrackingSelectOne = 0 };
@interface NSSegmentedControl : NSControl
@property NSInteger selectedSegment;
+ (instancetype)segmentedControlWithLabels:(NSArray<NSString *> *)l trackingMode:(NSUInteger)m target:(id)t action:(SEL)a;
@end
@interface NSSearchField : NSTextField
@end
@interface NSProgressIndicator : NSView
@property NSUInteger style, controlSize;
@property (getter=isDisplayedWhenStopped) BOOL displayedWhenStopped;
- (void)startAnimation:(id)s;
- (void)stopAnimation:(id)s;
@end

typedef struct { CGFloat top, left, bottom, right; } NSEdgeInsets;
enum { NSRightArrowFunctionKey = 0xF703 };
FRAMEWORK const NSPoint NSZeroPoint;
@interface NSBezierPath : NSObject
+ (NSBezierPath *)bezierPathWithRoundedRect:(NSRect)r xRadius:(CGFloat)x yRadius:(CGFloat)y;
- (void)fill;
@end
static const CGFloat NSVariableStatusItemLength = -1;
@interface NSStatusItem : NSObject
@property (readonly) NSButton *button;
@property (strong) NSMenu *menu;
@end
@interface NSStatusBar : NSObject
@property (class, readonly) NSStatusBar *systemStatusBar;
- (NSStatusItem *)statusItemWithLength:(CGFloat)n;
@end
@interface NSStackView : NSView
@property NSInteger orientation, alignment, distribution;
@property CGFloat spacing;
@property NSEdgeInsets edgeInsets;
+ (instancetype)stackViewWithViews:(NSArray<NSView *> *)v;
- (void)addView:(NSView *)v inGravity:(NSInteger)g;
@end
@interface NSGridView : NSView
@property CGFloat columnSpacing;
+ (instancetype)gridViewWithNumberOfColumns:(NSInteger)c rows:(NSInteger)r;
- (id)addRowWithViews:(NSArray<NSView *> *)v;
@end

FRAMEWORK NSString *const NSFontAttributeName, *const NSForegroundColorAttributeName;
@interface NSAttributedString : NSObject
- (instancetype)initWithString:(NSString *)s attributes:(NSDictionary<NSString *, id> *)a;
@end
@interface NSTextStorage : NSObject
- (void)appendAttributedString:(NSAttributedString *)s;
@end
@class NSScrollView;
@interface NSTextView : NSView
@property (copy) NSString *string;
@property (getter=isEditable) BOOL editable;
@property NSSize textContainerInset;
@property (readonly) NSTextStorage *textStorage;
+ (NSScrollView *)scrollableTextView;
@end
@interface NSScrollView : NSView
@property (strong) NSView *documentView;
@property NSUInteger borderType;
@property BOOL hasVerticalScroller;
@end
enum { NSTableViewLastColumnOnlyAutoresizingStyle = 4, NSTableViewFirstColumnOnlyAutoresizingStyle = 5 };
@class NSTableView;
@interface NSTableColumn : NSObject
@property (copy) NSString *identifier, *title;
@property CGFloat width;
- (instancetype)initWithIdentifier:(NSString *)i;
@end
@protocol NSTableViewDataSource <NSObject>
@optional
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t;
@end
@protocol NSTableViewDelegate <NSObject>
@optional
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)r;
- (void)tableViewSelectionDidChange:(NSNotification *)n;
- (BOOL)tableView:(NSTableView *)t shouldSelectRow:(NSInteger)r;
@end
@interface NSTableView : NSControl
@property (weak) id<NSTableViewDataSource> dataSource;
@property (weak) id<NSTableViewDelegate> delegate;
@property (readonly) NSInteger selectedRow;
@property NSUInteger columnAutoresizingStyle;
@property BOOL usesAlternatingRowBackgroundColors, allowsEmptySelection;
@property CGFloat rowHeight;
@property SEL doubleAction;
@property (readonly, copy) NSArray<NSTableColumn *> *tableColumns;
- (NSInteger)rowForView:(NSView *)v;
- (void)addTableColumn:(NSTableColumn *)c;
- (void)reloadData;
- (void)selectRowIndexes:(NSIndexSet *)i byExtendingSelection:(BOOL)e;
@end
@class NSOutlineView;
@protocol NSOutlineViewDataSource <NSObject>
@optional
- (NSInteger)outlineView:(NSOutlineView *)v numberOfChildrenOfItem:(id)i;
- (id)outlineView:(NSOutlineView *)v child:(NSInteger)n ofItem:(id)i;
- (BOOL)outlineView:(NSOutlineView *)v isItemExpandable:(id)i;
@end
@protocol NSOutlineViewDelegate <NSObject>
@optional
- (NSView *)outlineView:(NSOutlineView *)v viewForTableColumn:(NSTableColumn *)c item:(id)i;
- (BOOL)outlineView:(NSOutlineView *)v shouldSelectItem:(id)i;
@end
@interface NSOutlineView : NSTableView
@property (weak) id<NSOutlineViewDataSource> dataSource;
@property (weak) id<NSOutlineViewDelegate> delegate;
@property (assign) NSTableColumn *outlineTableColumn;
- (id)itemAtRow:(NSInteger)r;
- (void)expandItem:(id)i;
@end
typedef NSString *NSPasteboardType;
@class NSPasteboard, NSPasteboardItem;
@protocol NSPasteboardItemDataProvider <NSObject>
- (void)pasteboard:(NSPasteboard *)p item:(NSPasteboardItem *)i provideDataForType:(NSPasteboardType)t;
@end
@interface NSPasteboardItem : NSObject
- (BOOL)setData:(NSData *)d forType:(NSPasteboardType)t;
- (BOOL)setDataProvider:(id<NSPasteboardItemDataProvider>)p forTypes:(NSArray<NSPasteboardType> *)t;
@end
@interface NSPasteboard : NSObject
@property (readonly) NSInteger changeCount;
@property (readonly, copy) NSArray<NSPasteboardType> *types;
- (NSData *)dataForType:(NSPasteboardType)t;
- (BOOL)setData:(NSData *)d forType:(NSPasteboardType)t;
- (BOOL)writeObjects:(NSArray *)o;
@property (class, readonly, strong) NSPasteboard *generalPasteboard;
- (NSInteger)clearContents;
- (BOOL)setString:(NSString *)s forType:(NSString *)t;
@end
FRAMEWORK NSString *const NSPasteboardTypeString;
FRAMEWORK NSNotificationName const NSApplicationDidBecomeActiveNotification;

@interface NSScreen : NSObject
@property (class, readonly, strong) NSScreen *mainScreen;
@property (class, readonly, copy) NSArray<NSScreen *> *screens;
@property (readonly) NSRect frame, visibleFrame;
@property (readonly) CGFloat backingScaleFactor;
@end

@class NSNotification;
@protocol NSWindowDelegate <NSObject>
@optional
- (BOOL)windowShouldClose:(NSWindow *)w;
- (void)windowWillClose:(NSNotification *)n;
- (void)windowDidExitFullScreen:(NSNotification *)n;
- (void)windowDidEnterFullScreen:(NSNotification *)n;
- (void)windowDidEndLiveResize:(NSNotification *)n;
@end
@class NSAppearance;
@interface NSWindow : NSResponder
@property (strong) NSAppearance *appearance;
@property CGFloat alphaValue;
- (void)orderFront:(id)s;
@property BOOL hidesOnDeactivate;
@property (weak) id<NSWindowDelegate> delegate;
@property NSUInteger styleMask;
@property NSUInteger collectionBehavior;
@property (readonly) CGFloat backingScaleFactor;
- (void)orderOut:(id)s;
- (void)toggleFullScreen:(id)s;
+ (NSInteger)windowNumberAtPoint:(NSPoint)p belowWindowWithWindowNumber:(NSInteger)n;
- (void)performMiniaturize:(id)s;
- (NSPoint)convertPointFromScreen:(NSPoint)p;
- (NSRect)convertRectToScreen:(NSRect)r;
@property (weak) NSView *initialFirstResponder;
@property (readonly) NSRect frame;
@property NSInteger level;
@property (readonly) NSInteger windowNumber;
@property (strong) NSView *contentView;
@property (copy) NSString *title;
@property (copy) NSColor *backgroundColor;
@property (getter=isOpaque) BOOL opaque;
@property (getter=isReleasedWhenClosed) BOOL releasedWhenClosed;
@property (readonly, getter=isVisible) BOOL visible;
@property (readonly, getter=isKeyWindow) BOOL keyWindow;
@property BOOL hasShadow, ignoresMouseEvents;
- (instancetype)initWithContentRect:(NSRect)r styleMask:(NSUInteger)m backing:(NSUInteger)b defer:(BOOL)d;
- (void)setFrame:(NSRect)r display:(BOOL)d;
@property NSSize contentMinSize;
- (void)center;
- (void)layoutIfNeeded;
- (void)display;
- (void)invalidateShadow;
- (void)invalidateCursorRectsForView:(NSView *)v;
- (BOOL)makeFirstResponder:(NSResponder *)r;
- (void)makeKeyWindow;
- (void)makeKeyAndOrderFront:(id)s;
- (void)orderFrontRegardless;
- (void)displayIfNeeded;
@property NSInteger animationBehavior;
- (void)miniaturize:(id)s;
- (void)deminiaturize:(id)s;
@property (readonly, getter=isMiniaturized) BOOL miniaturized;
- (void)orderWindow:(NSInteger)o relativeTo:(NSInteger)w;
- (void)resignKeyWindow;
- (void)becomeKeyWindow;
- (void)close;
@end

enum { NSAlertFirstButtonReturn = 1000 };
enum { NSWindowAnimationBehaviorNone = 2, NSWindowAnimationBehaviorDocumentWindow = 3 };
extern NSString *const NSWindowDidDeminiaturizeNotification, *const NSApplicationDidResignActiveNotification, *const NSWorkspaceActiveSpaceDidChangeNotification;
@interface NSAlert : NSObject
@property (copy) NSString *messageText, *informativeText;
@property (strong) NSView *accessoryView;
@property (readonly, strong) NSWindow *window;
@property (readonly, copy) NSArray<NSButton *> *buttons;
- (NSButton *)addButtonWithTitle:(NSString *)t;
+ (NSAlert *)alertWithError:(NSError *)e;
- (NSInteger)runModal;
@end
@interface NSSavePanel : NSWindow
@property (copy) NSString *nameFieldStringValue;
@property (readonly, copy) NSURL *URL;
+ (NSSavePanel *)savePanel;
- (NSInteger)runModal;
@end

@class NSNotification;
@protocol NSApplicationDelegate <NSObject>
@optional
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)a;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a;
- (BOOL)applicationShouldHandleReopen:(NSApplication *)a hasVisibleWindows:(BOOL)v;
- (void)applicationDidFinishLaunching:(NSNotification *)n;
- (void)applicationWillTerminate:(NSNotification *)n;
- (NSMenu *)applicationDockMenu:(NSApplication *)a;
@end
@interface NSAppearance : NSObject
+ (NSAppearance *)appearanceNamed:(NSString *)n;
- (void)performAsCurrentDrawingAppearance:(void (^)(void))b;
@end
@interface NSRunningApplication : NSObject
@property(readonly) NSURL *bundleURL;
+ (instancetype)runningApplicationWithProcessIdentifier:(int)p;
+ (NSArray<NSRunningApplication *> *)runningApplicationsWithBundleIdentifier:(NSString *)i;
@property (readonly) pid_t processIdentifier;
@property (readonly, getter=isActive) BOOL active;
- (BOOL)activateWithOptions:(NSUInteger)o;
- (BOOL)terminate;
@property (readonly, getter=isFinishedLaunching) BOOL finishedLaunching;
@property (readonly) NSApplicationActivationPolicy activationPolicy;
@end
@interface NSDockTile : NSObject
@property (copy) NSString *badgeLabel;
@end
@interface NSApplication : NSResponder
@property (readonly, strong) NSDockTile *dockTile;
- (void)terminate:(id)s;
- (NSWindow *)windowWithWindowNumber:(NSInteger)n;
@property (readonly) NSArray<NSWindow *> *orderedWindows, *windows;
@property (readonly, strong) NSAppearance *effectiveAppearance;
@property (class, readonly, strong) NSApplication *sharedApplication;
@property NSApplicationActivationPolicy activationPolicy;
@property (readonly, weak) NSWindow *keyWindow;
@property (weak) id<NSApplicationDelegate> delegate;
@property (readonly, getter=isActive) BOOL active;
@property (strong) NSMenu *mainMenu;
@property (strong) NSImage *applicationIconImage;
- (void)activateIgnoringOtherApps:(BOOL)f;
- (NSInteger)requestUserAttention:(NSUInteger)kind;
- (void)cancelUserAttentionRequest:(NSInteger)n;
- (void)yieldActivationToApplication:(NSRunningApplication *)a;
@property (readonly, strong) NSEvent *currentEvent;
- (BOOL)sendAction:(SEL)a to:(id)t from:(id)f;
- (void)run;
@end
FRAMEWORK NSApplication *NSApp;

@interface NSColor : NSObject
@property (class, readonly, strong) NSColor *windowBackgroundColor, *secondaryLabelColor, *labelColor, *systemOrangeColor;
@property (class, readonly, strong) NSColor *blackColor, *clearColor, *textColor;
@property (readonly) CGColorRef CGColor __attribute__((objc_returns_inner_pointer));
+ (NSColor *)colorWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a;
- (void)setFill;
@end
@interface NSFont : NSObject
@property (class, readonly) CGFloat systemFontSize;
+ (NSFont *)systemFontOfSize:(CGFloat)s;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)s;
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)s weight:(CGFloat)w;
@end

@interface NSBitmapImageRep : NSObject
+ (instancetype)imageRepWithData:(NSData *)d;
@property (readonly) CGImageRef CGImage;
@property (readonly) NSInteger pixelsWide, pixelsHigh;
@property (readonly) unsigned char *bitmapData __attribute__((objc_returns_inner_pointer));
- (instancetype)initWithCGImage:(CGImageRef)i;
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)p pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h bitsPerSample:(NSInteger)b samplesPerPixel:(NSInteger)s hasAlpha:(BOOL)a
                                isPlanar:(BOOL)l colorSpaceName:(NSString *)c bytesPerRow:(NSInteger)r bitsPerPixel:(NSInteger)x;
- (NSData *)representationUsingType:(NSUInteger)t properties:(NSDictionary *)p;
@end

/* Accessibility, from ApplicationServices, which AppKit.h brings. */
typedef const struct __AXUIElement *AXUIElementRef;
typedef int32_t AXError;
FRAMEWORK CFTypeID AXUIElementGetTypeID(void);
FRAMEWORK AXUIElementRef AXUIElementCreateApplication(pid_t pid);
FRAMEWORK AXError AXUIElementSetMessagingTimeout(AXUIElementRef e, float seconds);
FRAMEWORK AXError AXUIElementCopyElementAtPosition(AXUIElementRef a, float x, float y, AXUIElementRef *e);
typedef const struct __AXValue *AXValueRef;
enum { kAXErrorCannotComplete = -25204, kAXValueTypeCGPoint = 1, kAXValueTypeCGSize = 2 };
FRAMEWORK AXValueRef AXValueCreate(uint32_t type, const void *value);
FRAMEWORK unsigned char AXValueGetValue(AXValueRef v, uint32_t type, void *value);

FRAMEWORK AXError AXUIElementCopyAttributeValue(AXUIElementRef e, CFStringRef name, CFTypeRef *value);
FRAMEWORK AXError AXUIElementCopyMultipleAttributeValues(AXUIElementRef e, CFArrayRef names, uint32_t options, CFArrayRef *values);
FRAMEWORK AXError AXUIElementSetAttributeValue(AXUIElementRef e, CFStringRef name, CFTypeRef value);
FRAMEWORK AXError AXUIElementPerformAction(AXUIElementRef e, CFStringRef name);
