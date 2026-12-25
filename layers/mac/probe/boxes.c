/* How to measure a glyph in recovery: CoreText's way, which ended Java, and CoreGraphics' own. */
#include <CoreText/CoreText.h>
#include <stdio.h>

int main(int argc, char **argv)
{
	double size = argc > 1 ? 1 : 14;
	CTFontRef f = CTFontCreateWithName(CFSTR("Helvetica"), size, NULL);
	UniChar text[] = {'t', 'x'};
	CGGlyph g[2];
	CGRect b[2];
	int raw[4];

	printf("glyphs %d %d %d\n", CTFontGetGlyphsForCharacters(f, text, g, 2), g[0], g[1]);
	CGFontRef c = CTFontCopyGraphicsFont(f, NULL);
	printf("CoreGraphics: %d", CGFontGetGlyphBBoxes(c, g, 2, b));
	printf(" %g %g %g %g of %d\n", b[1].origin.x, b[1].origin.y, b[1].size.width, b[1].size.height, CGFontGetUnitsPerEm(c));
	fflush(stdout);
	(void)raw;
	CTFontGetBoundingRectsForGlyphs(f, kCTFontOrientationDefault, g, b, 2);
	printf("CoreText: %g %g %g %g\n", b[1].origin.x, b[1].origin.y, b[1].size.width, b[1].size.height);
	return 0;
}
