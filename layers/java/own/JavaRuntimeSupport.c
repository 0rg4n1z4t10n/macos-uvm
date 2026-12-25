/*
 * Java measures and draws glyphs with six functions of Apple's JavaRuntimeSupport, which recovery lacks. These do it with CoreText and
 * CoreGraphics, which it has. Written from how OpenJDK calls them (src/java.desktop/macosx/native/libawt_lwawt/font). tools/stubs.py
 * compiles this into the stand-in, where the rest of the framework, for windows, does nothing.
 */
#include <stdbool.h>
#include <stdint.h>

typedef struct { double x, y, width, height; } Rect;
typedef struct { double a, b, c, d, tx, ty; } Transform;
typedef const void *Ref;
typedef struct { long location, length; } Range;

extern Rect CTFontGetBoundingRectsForGlyphs(Ref font, uint32_t orientation, const uint16_t *glyphs, Rect *boxes, long count);
extern Ref CTFontCreateForString(Ref font, Ref string, Range range);
extern Ref CTFontCopyPostScriptName(Ref font);
extern Rect CGRectApplyAffineTransform(Rect box, Transform t);
extern bool CGRectIsNull(Rect box), CGRectIsInfinite(Rect box);
extern void CGContextSetShouldAntialias(void *c, bool on), CGContextSetShouldSmoothFonts(void *c, bool on);
extern void CGContextSetShouldSubpixelPositionFonts(void *c, bool on), CGContextSetShouldSubpixelQuantizeFonts(void *c, bool on);
extern Ref CFStringCreateWithCharacters(Ref allocator, const uint16_t *text, long count);
extern unsigned char CFStringHasPrefix(Ref string, Ref prefix);
extern void CFRelease(Ref object);

/* The hints are the numbers of sun.awt.SunHints. */
enum { SMOOTH = 1, FRACTIONAL = 2, FOUR_BY_COLOR = 4 };

uint32_t JRSFontGetRenderingStyleForHints(int metrics, int antialias)
{
	return (antialias != 1 ? SMOOTH : 0) | (metrics == 2 ? FRACTIONAL : 0) | (antialias >= 4 ? FOUR_BY_COLOR : 0);
}

bool JRSFontStyleUsesFractionalMetrics(uint32_t style)
{
	return (style & FRACTIONAL) != 0;
}

uint32_t JRSFontAlignStyleForFractionalMeasurement(uint32_t style)
{
	return style;
}

void JRSFontSetRenderingStyleOnContext(void *context, uint32_t style)
{
	CGContextSetShouldAntialias(context, (style & SMOOTH) != 0);
	CGContextSetShouldSmoothFonts(context, (style & FOUR_BY_COLOR) != 0);
	CGContextSetShouldSubpixelPositionFonts(context, (style & FRACTIONAL) != 0);
	CGContextSetShouldSubpixelQuantizeFonts(context, (style & FRACTIONAL) != 0);
}

/* Java ignores the result but calls it as a function that returns one, like CoreText's, which shifts every argument by one. */
Rect JRSFontGetBoundingBoxesForGlyphsAndStyle(Ref font, const Transform *t, uint32_t style, const uint16_t *glyphs, unsigned long count, Rect *boxes)
{
	Rect all = CTFontGetBoundingRectsForGlyphs(font, 0, glyphs, boxes, (long)count);

	for (unsigned long i = 0; i < count; i++)
		boxes[i] = CGRectIsNull(boxes[i]) || CGRectIsInfinite(boxes[i]) ? (Rect){0, 0, 0, 0} : CGRectApplyAffineTransform(boxes[i], *t);
	return CGRectApplyAffineTransform(all, *t);
}

Ref JRSFontCreateFallbackFontForCharacters(Ref font, const uint16_t *text, unsigned long count)
{
	static const uint16_t last[] = {'L', 'a', 's', 't', 'R', 'e', 's', 'o', 'r', 't'};
	Ref string = CFStringCreateWithCharacters(0, text, (long)count), found = CTFontCreateForString(font, string, (Range){0, (long)count});

	CFRelease(string);
	if (found) {
		Ref name = CTFontCopyPostScriptName(found), none = CFStringCreateWithCharacters(0, last, 10);
		bool useless = name && CFStringHasPrefix(name, none);

		CFRelease(none);
		if (name)
			CFRelease(name);
		if (useless) {
			CFRelease(found);
			found = 0;
		}
	}
	return found;
}
