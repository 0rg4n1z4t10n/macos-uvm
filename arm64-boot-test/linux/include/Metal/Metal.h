#pragma once
#import <Foundation/Foundation.h>
#include <IOSurface/IOSurfaceRef.h>

typedef struct { NSUInteger x, y, z; } MTLOrigin;
typedef struct { NSUInteger width, height, depth; } MTLSize;
typedef struct { MTLOrigin origin; MTLSize size; } MTLRegion;
typedef struct { double red, green, blue, alpha; } MTLClearColor;
static inline MTLOrigin MTLOriginMake(NSUInteger x, NSUInteger y, NSUInteger z) { return (MTLOrigin){x, y, z}; }
static inline MTLSize MTLSizeMake(NSUInteger w, NSUInteger h, NSUInteger d) { return (MTLSize){w, h, d}; }
static inline MTLRegion MTLRegionMake2D(NSUInteger x, NSUInteger y, NSUInteger w, NSUInteger h) { return (MTLRegion){{x, y, 0}, {w, h, 1}}; }
static inline MTLClearColor MTLClearColorMake(double r, double g, double b, double a) { return (MTLClearColor){r, g, b, a}; }

typedef enum : NSUInteger { MTLPixelFormatBGRA8Unorm = 80 } MTLPixelFormat;
typedef enum : NSUInteger { MTLStorageModeShared = 0, MTLStorageModeManaged = 1, MTLStorageModePrivate = 2 } MTLStorageMode;
typedef NSUInteger MTLTextureUsage;
enum { MTLTextureUsageShaderRead = 1, MTLTextureUsageShaderWrite = 2, MTLTextureUsageRenderTarget = 4 };
enum { MTLResourceStorageModeShared = 0, MTLLoadActionClear = 2, MTLStoreActionStore = 1, MTLPrimitiveTypeTriangle = 3 };

@protocol MTLDevice, MTLFunction, MTLComputePipelineState, MTLRenderPipelineState;
typedef struct { uint8_t red, green, blue, alpha; } MTLTextureSwizzleChannels;
@interface MTLTextureDescriptor : NSObject
@property NSUInteger textureType, resourceOptions;
@property MTLTextureSwizzleChannels swizzle;
@property MTLTextureUsage usage;
@property MTLStorageMode storageMode;
+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(MTLPixelFormat)f width:(NSUInteger)w height:(NSUInteger)h mipmapped:(BOOL)m;
@end
@protocol MTLTexture <NSObject>
@property (readonly) NSUInteger width, height;
@property (readonly) MTLStorageMode storageMode;
@property (readonly) IOSurfaceRef iosurface;
- (void)getBytes:(void *)b bytesPerRow:(NSUInteger)n fromRegion:(MTLRegion)r mipmapLevel:(NSUInteger)l;
@end
@protocol MTLBuffer <NSObject>
@property (readonly) NSUInteger length;
- (void *)contents __attribute__((objc_returns_inner_pointer));
@end
@interface MTLRenderPassColorAttachmentDescriptor : NSObject
@property (strong) id<MTLTexture> texture;
@property NSUInteger loadAction, storeAction;
@property MTLClearColor clearColor;
@end
@interface MTLRenderPassColorAttachmentDescriptorArray : NSObject
- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)i;
@end
@interface MTLRenderPassDescriptor : NSObject
@property (readonly) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@end
@interface MTLRenderPipelineColorAttachmentDescriptor : NSObject
@property MTLPixelFormat pixelFormat;
@end
@interface MTLRenderPipelineColorAttachmentDescriptorArray : NSObject
- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)i;
@end
@interface MTLRenderPipelineDescriptor : NSObject
@property (strong) id<MTLFunction> vertexFunction, fragmentFunction;
@property (readonly) MTLRenderPipelineColorAttachmentDescriptorArray *colorAttachments;
@end
@protocol MTLLibrary <NSObject>
- (id<MTLFunction>)newFunctionWithName:(NSString *)n;
@end
@protocol MTLBlitCommandEncoder <NSObject>
- (void)fillBuffer:(id<MTLBuffer>)b range:(NSRange)r value:(uint8_t)v;
- (void)copyFromTexture:(id<MTLTexture>)t sourceSlice:(NSUInteger)s sourceLevel:(NSUInteger)l sourceOrigin:(MTLOrigin)o sourceSize:(MTLSize)z toBuffer:(id<MTLBuffer>)b
      destinationOffset:(NSUInteger)at destinationBytesPerRow:(NSUInteger)row destinationBytesPerImage:(NSUInteger)image;
- (void)endEncoding;
@end
@protocol MTLComputeCommandEncoder <NSObject>
- (void)setComputePipelineState:(id<MTLComputePipelineState>)s;
- (void)setTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i;
- (void)dispatchThreadgroups:(MTLSize)g threadsPerThreadgroup:(MTLSize)t;
- (void)endEncoding;
@end
@protocol MTLRenderCommandEncoder <NSObject>
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)s;
- (void)drawPrimitives:(NSUInteger)p vertexStart:(NSUInteger)s vertexCount:(NSUInteger)n;
- (void)endEncoding;
@end
@protocol MTLCommandBuffer <NSObject>
@property (readonly) NSUInteger status;
@property (readonly) NSError *error;
- (void)addCompletedHandler:(void (^)(id<MTLCommandBuffer>))h;
- (void)commit;
- (id<MTLBlitCommandEncoder>)blitCommandEncoder;
- (id<MTLComputeCommandEncoder>)computeCommandEncoder;
- (id<MTLRenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)d;
@end
@protocol MTLCommandQueue <NSObject>
- (id<MTLCommandBuffer>)commandBuffer;
@end
@protocol MTLDevice <NSObject>
@property (readonly) NSString *name;
@property (readonly) BOOL hasUnifiedMemory;
- (id<MTLCommandQueue>)newCommandQueue;
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)n options:(NSUInteger)o;
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d;
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d iosurface:(IOSurfaceRef)s plane:(NSUInteger)p;
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)s options:(id)o error:(NSError **)e;
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)f error:(NSError **)e;
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d error:(NSError **)e;
@end
FRAMEWORK id<MTLDevice> MTLCreateSystemDefaultDevice(void) __attribute__((ns_returns_retained));
