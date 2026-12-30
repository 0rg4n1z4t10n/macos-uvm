#pragma once
#include "lift.h"

/* What macOS 11's programs need to draw with the graphics card and recovery lacks, by their paths: the card's Metal file, the compiler for its shaders, and Metal's library for sending calls on. */
#define CARD_BUNDLE "/System/Library/Extensions/AppleParavirtGPUMetalIOGPUFamily.bundle"
#define CARD_METAL CARD_BUNDLE "/Contents/MacOS/AppleParavirtGPUMetalIOGPUFamily"
#define CARD_COMPILER CARD_BUNDLE "/Contents/Resources/libAppleParavirtCompilerPluginIOGPUFamily.dylib"
#define CARD_SERIALIZER "/System/Library/PrivateFrameworks/MetalSerializer.framework/Versions/A/MetalSerializer"
#define CARD_CACHE "/System/Library/dyld/dyld_shared_cache_arm64e"

/* The bundle lies in the folder TO already. CACHE reads the library cache of the full system of the release that is to start. */
bool card_files(const char *to, cache_reader cache, void *ctx, char why[200]);
