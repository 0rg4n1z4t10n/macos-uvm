#pragma once
/* lab only: UVM_ENC=N writes down what the card draws, N lines at most */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#define SYM(type, name) ((type)dlsym(RTLD_DEFAULT, #name))
#define object_getClass(o) SYM(Class (*)(id), object_getClass)(o)
#define class_getName(c) SYM(const char *(*)(Class), class_getName)(c)
#define imp_implementationWithBlock(b) SYM(IMP (*)(id), imp_implementationWithBlock)(b)
#define method_getImplementation(m) SYM(IMP (*)(Method), method_getImplementation)(m)
#define method_setImplementation(m, i) SYM(IMP (*)(Method, IMP), method_setImplementation)(m, i)
#define class_addMethod(c, s, i, t) SYM(BOOL (*)(Class, SEL, IMP, const char *), class_addMethod)(c, s, i, t)
#define method_getTypeEncoding(m) SYM(const char *(*)(Method), method_getTypeEncoding)(m)
static int enc_left;
#define ENC(...) do { if (enc_left > 0) enc_left--, printf("enc " __VA_ARGS__), puts(""); } while (0)
static unsigned long num(id o, NSString *path) { @try { return [(NSNumber *)[o valueForKeyPath:path] unsignedIntegerValue]; } @catch (NSException *e) { return 99; } }
static NSString *str(id o, NSString *path) { @try { return [[o valueForKeyPath:path] description]; } @catch (NSException *e) { return @"?"; } }
static id at0(id o, int i) { return [o colorAttachments][i]; }
static NSString *tex(id t) { return t ? [NSString stringWithFormat:@"%lux%lu f%lu type%lu use%lu mode%lu parent%d", num(t, @"width"), num(t, @"height"), num(t, @"pixelFormat"), num(t, @"textureType"), num(t, @"usage"), num(t, @"storageMode"), [t valueForKey:@"parentTexture"] != nil] : @"none"; }
static void enc_swap(Class c, NSString *name, id (^make)(IMP was)) {
    SEL s = NSSelectorFromString(name); Method m = class_getInstanceMethod(c, s); if (!m) { printf("enc no %s\n", name.UTF8String); return; }
    IMP was = method_getImplementation(m), now = imp_implementationWithBlock(make(was)); if (!class_addMethod(c, s, now, method_getTypeEncoding(m))) method_setImplementation(m, now);
}
static void enc_watch(id<MTLDevice> gpu, id<MTLCommandQueue> q) {
    const char *e = getenv("UVM_ENC"); if (!e) return; enc_left = atoi(e);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:4 height:4 mipmapped:NO]; d.usage = MTLTextureUsageRenderTarget;
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; p.colorAttachments[0].texture = [gpu newTextureWithDescriptor:d];
    id<MTLCommandBuffer> b = [q commandBuffer]; id r = [b renderCommandEncoderWithDescriptor:p]; Class c = object_getClass(r); [r endEncoding]; Class bc = object_getClass(b), dc = object_getClass(gpu); [b commit];
    printf("enc class %s %s\n", class_getName(c), class_getName(bc));
    enc_swap(bc, @"renderCommandEncoderWithDescriptor:", ^id(IMP w) { return (id)^id(id s, MTLRenderPassDescriptor *x) { ENC("pass %s load %lu store %lu resolve %s color1 %s", tex([(id)x.colorAttachments[0] valueForKey:@"texture"]).UTF8String, num(at0(x, 0), @"loadAction"), num(at0(x, 0), @"storeAction"), tex([(id)x.colorAttachments[0] valueForKey:@"resolveTexture"]).UTF8String, tex([(id)x.colorAttachments[1] valueForKey:@"texture"]).UTF8String); return ((id (*)(id, SEL, id))w)(s, NSSelectorFromString(@"renderCommandEncoderWithDescriptor:"), x); }; });
    enc_swap(c, @"setFragmentTexture:atIndex:", ^id(IMP w) { return (id)^(id s, id t, NSUInteger i) { ENC("  texture %lu %s", (unsigned long)i, tex(t).UTF8String); ((void (*)(id, SEL, id, NSUInteger))w)(s, NSSelectorFromString(@"setFragmentTexture:atIndex:"), t, i); }; });
    enc_swap(c, @"setFragmentTextures:withRange:", ^id(IMP w) { return (id)^(id s, const id __unsafe_unretained *t, NSRange g) { for (NSUInteger i = 0; i < g.length; i++) ENC("  textures %lu %s", (unsigned long)(g.location + i), tex(t[i]).UTF8String); ((void (*)(id, SEL, const id __unsafe_unretained *, NSRange))w)(s, NSSelectorFromString(@"setFragmentTextures:withRange:"), t, g); }; });
    enc_swap(c, @"setRenderPipelineState:", ^id(IMP w) { return (id)^(id s, id t) { ENC("  program %p %s", (__bridge void *)t, str(t, @"label").UTF8String ?: ""); ((void (*)(id, SEL, id))w)(s, NSSelectorFromString(@"setRenderPipelineState:"), t); }; });
    enc_swap(c, @"drawPrimitives:vertexStart:vertexCount:", ^id(IMP w) { return (id)^(id s, NSUInteger t, NSUInteger a, NSUInteger n) { ENC("  draw %lu from %lu, %lu", (unsigned long)t, (unsigned long)a, (unsigned long)n); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger))w)(s, NSSelectorFromString(@"drawPrimitives:vertexStart:vertexCount:"), t, a, n); }; });
    enc_swap(c, @"drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:", ^id(IMP w) { return (id)^(id s, NSUInteger t, NSUInteger n, NSUInteger k, id b2, NSUInteger o) { ENC("  draw indexed %lu, %lu", (unsigned long)t, (unsigned long)n); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, id, NSUInteger))w)(s, NSSelectorFromString(@"drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:"), t, n, k, b2, o); }; });
    enc_swap(dc, @"newRenderPipelineStateWithDescriptor:error:", ^id(IMP w) { return (id)^id(id s, id x, NSError **y) { id r2 = ((id (*)(id, SEL, id, NSError **))w)(s, NSSelectorFromString(@"newRenderPipelineStateWithDescriptor:error:"), x, y); ENC("made program %p: %s %s label %s blend %d %lu>%lu %lu>%lu mask %lx f%lu", (__bridge void *)r2, str(x, @"vertexFunction.name").UTF8String, str(x, @"fragmentFunction.name").UTF8String ?: "-", str(x, @"label").UTF8String ?: "", (int)num(at0(x, 0), @"blendingEnabled"), num(at0(x, 0), @"sourceRGBBlendFactor"), num(at0(x, 0), @"destinationRGBBlendFactor"), num(at0(x, 0), @"sourceAlphaBlendFactor"), num(at0(x, 0), @"destinationAlphaBlendFactor"), num(at0(x, 0), @"writeMask"), num(at0(x, 0), @"pixelFormat")); return r2; }; });
    enc_swap(dc, @"newTextureWithDescriptor:", ^id(IMP w) { return (id)^id(id s, id x) { id r2 = ((id (*)(id, SEL, id))w)(s, NSSelectorFromString(@"newTextureWithDescriptor:"), x); if (num(x, @"width") < 100 && num(x, @"height") < 100) ENC("made texture %s", tex(r2).UTF8String); return r2; }; });
}
