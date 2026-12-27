#pragma once
/* The guest's side of clip.h. The Mac's clipboard stands on the guest's as a promise, which is asked for when a program pastes. */
#include "clip.h"

static NSInteger clip_seen = -1;
static dispatch_semaphore_t clip_came;
static NSData *clip_answer;
static char clip_asked;

@interface Promise : NSObject <NSPasteboardItemDataProvider>
@end
@implementation Promise
- (void)pasteboard:(NSPasteboard *)p item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
    char letter = 0;
    for (size_t i = 0; i < CLIP_KINDS; i++) if ([type isEqual:@(clip_kinds[i].type)]) letter = clip_kinds[i].letter;
    while (!dispatch_semaphore_wait(clip_came, DISPATCH_TIME_NOW)) {}
    clip_asked = letter;
    tell([NSString stringWithFormat:@"clip want %c\n", letter]);
    NSData *d = dispatch_semaphore_wait(clip_came, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) ? nil : clip_answer;
    clip_asked = 0;
    [item setData:d ?: [NSData data] forType:type];
}
@end

/* A line from the host after "clip ". Runs on the input's thread, while the main thread may wait for an answer. */
static void clip_line(const char *s) {
    if (!strncmp(s, "data ", 5) && s[5] && s[5] == clip_asked) {
        clip_answer = [[NSData alloc] initWithBase64EncodedString:[@(s[6] ? s + 7 : "") stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet] options:0];
        dispatch_semaphore_signal(clip_came);
        return;
    }
    NSString *letters = strncmp(s, "offer ", 6) ? nil : [@(s + 6) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    dispatch_async(dispatch_get_main_queue(), ^{
        static bool ours;
        static Promise *promise;
        NSPasteboard *p = NSPasteboard.generalPasteboard;
        if (!letters.length && !(ours && p.changeCount == clip_seen)) return;
        [p clearContents];
        ours = letters.length;
        if (ours) {
            NSMutableArray *types = [NSMutableArray array];
            for (NSUInteger i = 0; i < letters.length; i++) if (clip_type((char)[letters characterAtIndex:i])) [types addObject:clip_type((char)[letters characterAtIndex:i])];
            NSPasteboardItem *item = [NSPasteboardItem new];
            [item setDataProvider:promise = promise ?: [Promise new] forTypes:types];
            [p writeObjects:@[item]];
        }
        clip_seen = p.changeCount;
    });
}

/* Tells what a program has copied. */
static void clip_look(void) {
    NSPasteboard *p = NSPasteboard.generalPasteboard;
    NSInteger now = p.changeCount;
    bool first = clip_seen < 0;
    if (now == clip_seen) return;
    clip_seen = now;
    NSArray *types = p.types;
    if (first || !types.count || clip_secret(types)) return;
    NSMutableString *line = [NSMutableString stringWithString:@"clip give"];
    NSString *letters = clip_letters(types);
    for (NSUInteger i = 0; i < letters.length; i++) {
        NSData *d = [p dataForType:clip_type((char)[letters characterAtIndex:i])];
        if (d.length && d.length <= CLIP_MOST) [line appendFormat:@" %c:%@", [letters characterAtIndex:i], [d base64EncodedStringWithOptions:0]];
    }
    if (line.length > 9) [line appendString:@"\n"], tell(line);
}
