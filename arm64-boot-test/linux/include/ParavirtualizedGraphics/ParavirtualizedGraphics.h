#pragma once
#import <Metal/Metal.h>

@class NSBitmapImageRep;

typedef struct { uint16_t x, y; } PGDisplayCoord_t;

@interface PGDisplayMode : NSObject
- (instancetype)initWithSizeInPixels:(PGDisplayCoord_t)s refreshRateInHz:(double)r;
@end
@interface PGDisplayDescriptor : NSObject
@property (copy) NSString *name;
@property NSSize sizeInMillimeters;
@property (strong) dispatch_queue_t queue;
@property (copy) void (^modeChangeHandler)(PGDisplayCoord_t, uint32_t format);
@property (copy) void (^newFrameEventHandler)(void);
@property (copy) void (^cursorGlyphHandler)(NSBitmapImageRep *, PGDisplayCoord_t);
@property (copy) void (^cursorShowHandler)(BOOL);
@property (copy) void (^cursorMoveHandler)(void);
@end
@protocol PGDisplay
@property (readonly) MTLTextureUsage minimumTextureUsage;
@property (readonly) NSUInteger guestPresentCount;
@property (copy) NSArray<PGDisplayMode *> *modeList;
- (BOOL)encodeCurrentFrameToCommandBuffer:(id<MTLCommandBuffer>)b texture:(id<MTLTexture>)t region:(MTLRegion)r;
@end
@interface PGDeviceDescriptor : NSObject
@property (strong) id<MTLDevice> device;
@property size_t mmioLength;
@property (copy) void (^raiseInterrupt)(uint32_t);
@end
@protocol PGDevice
- (id<PGDisplay>)newDisplayWithDescriptor:(PGDisplayDescriptor *)d port:(NSUInteger)p serialNum:(uint32_t)n;
- (uint32_t)mmioReadAtOffset:(size_t)at;
- (void)mmioWriteAtOffset:(size_t)at value:(uint32_t)v;
@end
