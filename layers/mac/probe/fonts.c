/* fonts [FILE.ttf]: which fonts the system finds, and whether it can draw text with its own and with one from a file. */
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>
#include <stdio.h>
#include <stdlib.h>

static int draw(CTFontRef font)
{
	enum { W = 120, H = 30 };
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	unsigned char *pixels = calloc(W * H, 4);
	CGContextRef c = CGBitmapContextCreate(pixels, W, H, 8, W * 4, space, kCGImageAlphaPremultipliedLast);
	CGFloat white[] = {1, 1, 1, 1};
	CFTypeRef keys[] = {kCTFontAttributeName, kCTForegroundColorAttributeName}, values[] = {font, CGColorCreate(space, white)};
	CFDictionaryRef how = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CTLineRef line = CTLineCreateWithAttributedString(CFAttributedStringCreate(NULL, CFSTR("text"), how));
	int n = 0;

	CGContextSetTextPosition(c, 4, 8);
	CTLineDraw(line, c);
	for (int i = 0; i < W * H; i++)
		n += pixels[i * 4] > 0;
	return n;
}

static void show(const char *what, CTFontRef font)
{
	char name[200] = "none";
	if (font == NULL) {
		printf("%s: no font\n", what);
		return;
	}
	CFStringGetCString(CTFontCopyPostScriptName(font), name, sizeof name, kCFStringEncodingUTF8);
	printf("%s: %s, %d pixels\n", what, name, draw(font));
	fflush(stdout);
}

int main(int argc, char **argv)
{
	CFArrayRef all = CTFontManagerCopyAvailableFontFamilyNames();
	printf("families: %ld\n", all ? CFArrayGetCount(all) : -1L);
	fflush(stdout);
	show("Helvetica", CTFontCreateWithName(CFSTR("Helvetica"), 14, NULL));
	show("Menlo", CTFontCreateWithName(CFSTR("Menlo"), 14, NULL));
	show("the system's", CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 14, NULL));
	for (int i = 1; i < argc; i++) {
		CGDataProviderRef p = CGDataProviderCreateWithFilename(argv[i]);
		CGFontRef g = p ? CGFontCreateWithDataProvider(p) : NULL;
		show(argv[i], g ? CTFontCreateWithGraphicsFont(g, 14, NULL, NULL) : NULL);
	}
	return 0;
}
