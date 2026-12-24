/* Cases with their expected text, then mutated input for a sanitizer build: kctrim_test [ROUNDS [FILE...]] */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "kctrim.h"

#define HEAD "<?xml version=\"1.0\"?><!DOCTYPE plist PUBLIC \"x\" \"y\"><plist version=\"1.0\">"
#define LIST(x) "<dict><key>_PrelinkInfoDictionary</key><array>" x "</array><key>_PrelinkKCID</key><data>AAAA</data></dict>"
#define K(id, rest) "<dict><key>CFBundleIdentifier</key><string>" id "</string>" rest "</dict>"
#define PERS(x) "<key>IOKitPersonalities</key><dict>" x "</dict>"
#define P(name, class, module) "<key>" name "</key><dict><key>IOProviderClass</key><string>" class "</string>" \
	"<key>CFBundleIdentifier</key><string>" module "</string></dict>"
#define WAIT(name) "<key>IOResourceMatch</key><string>" name "</string>"
#define LIBS(id) "<key>OSBundleLibraries</key><dict><key>" id "</key><string>1.0</string></dict>"

/* The context lists what may go: k:BUNDLE, l:BUNDLE, p:PROVIDER, y:KEY, w:IOCLASS; "*" for all of a sort. */
static int
listed(void *ctx, enum kc_trim_what what, const char *bundle, size_t bundle_len, const char *name, size_t name_len)
{
	const char *want = what >= KC_TRIM_PERSONALITY ? name : bundle;
	size_t len = what >= KC_TRIM_PERSONALITY ? name_len : bundle_len;

	for (const char *p = ctx; *p != 0; p += strcspn(p, " "), p += *p == ' ') {
		size_t n = strcspn(p, " ") - 2;
		if (p[0] == "klpyw"[what] && ((n == 1 && p[2] == '*') || (want != NULL && n == len && memcmp(p + 2, want, n) == 0)))
			return 1;
	}
	return 0;
}

static const struct {
	const char *name, *go, *in, *out;	/* out NULL: unchanged */
} cases[] = {
	{"nothing may go", "", LIST(K("a", PERS(P("x", "C", "a")))), NULL},
	{"wrapper stays", "k:a", HEAD LIST(K("a", PERS(P("x", "C", "a"))) K("b", "")) "</plist>\n", HEAD LIST(K("b", "")) "</plist>\n"},
	{"one personality", "p:C", LIST(K("a", PERS(P("x", "C", "a") P("y", "D", "a")))), LIST(K("a", PERS(P("y", "D", "a"))))},
	{"last personality takes the key", "p:*", LIST(K("a", PERS(P("x", "C", "a") P("y", "D", "a")) LIBS("b"))), LIST(K("a", LIBS("b")))},
	{"by architecture", "p:*", LIST(K("a", "<key>IOKitPersonalities_x86_64</key><dict>" P("x", "C", "a") "</dict>")), LIST(K("a", ""))},
	{"nested personality", "p:C", LIST(K("a", PERS("<key>x</key><dict><key>q</key><dict><key>r</key><array><set><true/></set><dict/></array></dict>"
	    "<key>IOProviderClass</key><string>C</string></dict>" P("y", "D", "a")))), LIST(K("a", PERS(P("y", "D", "a"))))},
	{"starts early", "w:A", LIST(K("a", PERS("<key>x</key><dict><key>IOClass</key><string>A</string>" WAIT("IOBSD") "</dict>"
	    "<key>y</key><dict><key>IOClass</key><string>B</string>" WAIT("IOBSD") "</dict><key>z</key><dict><key>IOClass</key><string>A</string>" WAIT("x") "</dict>"))),
	    LIST(K("a", PERS("<key>x</key><dict><key>IOClass</key><string>A</string></dict>"
	    "<key>y</key><dict><key>IOClass</key><string>B</string>" WAIT("IOBSD") "</dict><key>z</key><dict><key>IOClass</key><string>A</string>" WAIT("x") "</dict>")))},
	{"waits for more than one", "w:*", LIST(K("a", PERS("<key>x</key><dict><key>IOClass</key><string>A</string><key>IOResourceMatch</key>"
	    "<array><string>IOBSD</string><string>x</string></array></dict>"))), NULL},
	{"shared, so it waits", "w:*", LIST(K("a", PERS("<key>x</key><dict ID=\"1\"><key>IOClass</key><string>A</string>" WAIT("IOBSD") "</dict><key>y</key><dict IDREF=\"1\"/>"))), NULL},
	{"keys", "y:DTXcode y:CFBundleVersion y:OSBundleRequired", LIST(K("a", "<key>DTXcode</key><string>1</string><key>CFBundleVersion</key>"
	    "<string>1</string><key>OSBundleRequired</key><string>Root</string>")),
	    LIST(K("a", "<key>CFBundleVersion</key><string>1</string><key>OSBundleRequired</key><string>Root</string>"))},
	{"library in use stays", "l:b", LIST(K("b", "") K("a", LIBS("b"))), NULL},
	{"library chain goes", "l:* k:a", LIST(K("c", "") K("b", LIBS("c")) K("a", PERS(P("x", "C", "a")) LIBS("b")) K("d", PERS(P("x", "C", "d")))),
	    LIST(K("d", PERS(P("x", "C", "d"))))},
	{"library chain stays, quiet", "l:* k:b k:c", LIST(K("c", PERS(P("x", "C", "c"))) K("b", PERS(P("x", "C", "b")) LIBS("c")) K("a", PERS(P("x", "C", "a")) LIBS("b"))),
	    LIST(K("c", "") K("b", LIBS("c")) K("a", PERS(P("x", "C", "a")) LIBS("b")))},
	{"library that is not there", "l:x k:x", LIST(K("a", LIBS("gone"))), NULL},
	{"module of a codeless kext stays", "k:b", LIST(K("b", PERS(P("x", "C", "b"))) K("a", PERS(P("x", "C", "b")))), LIST(K("b", "") K("a", PERS(P("x", "C", "b"))))},
	{"both go", "k:*", LIST(K("b", PERS(P("x", "C", "b"))) K("a", PERS(P("x", "C", "b")))), LIST("")},
	{"kernel module of a dext stays", "l:b", LIST(K("b", "") K("a", PERS("<key>x</key><dict><key>CFBundleIdentifierKernel</key><string>b</string></dict>"))), NULL},
	{"security", "k:* l:*", LIST(K("a", "<key>AppleSecurityExtension</key><true/>") K("com.apple.kec.x", "") K("com.apple.kpi.x", "")
	    K("com.apple.driver.KextExcludeList", "") K("b", "<key>OSKernelResource</key><true/>") K("c", "<key>AppleSecurityExtension</key><false/>")),
	    LIST(K("a", "<key>AppleSecurityExtension</key><true/>") K("com.apple.kec.x", "") K("com.apple.kpi.x", "")
	    K("com.apple.driver.KextExcludeList", "") K("b", "<key>OSKernelResource</key><true/>"))},
	{"unused IDs", "", "<dict ID=\"0\"><key>_PrelinkInfoDictionary</key><array ID=\"1\"><dict ID=\"2\"><key>CFBundleIdentifier</key><string ID=\"3\">a</string>"
	    "<key>n</key><integer size=\"64\" ID=\"4\">0x1f</integer><key>m</key><integer ID=\"5\" size=\"64\">7</integer><key>o</key><string IDREF=\"3\"/><key>e</key><string ID=\"6\"/></dict></array></dict>",
	    "<dict><key>_PrelinkInfoDictionary</key><array><dict><key>CFBundleIdentifier</key><string ID=\"3\">a</string>"
	    "<key>n</key><integer size=\"64\">0x1f</integer><key>m</key><integer size=\"64\">7</integer><key>o</key><string IDREF=\"3\"/><key>e</key><string/></dict></array></dict>"},
	{"object moves to its first user", "k:a", LIST(K("a", PERS("<key>x</key><dict><key>v</key><string ID=\"7\">long text</string></dict>"))
	    K("b", "<key>u</key><string IDREF=\"7\"/><key>w</key><string IDREF=\"7\"/>")),
	    LIST(K("b", "<key>u</key><string ID=\"7\">long text</string><key>w</key><string IDREF=\"7\"/>"))},
	{"object inside a moved object", "k:a", LIST(K("a", PERS("<key>x</key><dict ID=\"8\"><key>v</key><string ID=\"7\">t</string></dict>"))
	    K("b", "<key>u</key><string IDREF=\"7\"/><key>w</key><dict IDREF=\"8\"/>")),
	    LIST(K("b", "<key>u</key><string ID=\"7\">t</string><key>w</key><dict><key>v</key><reference IDREF=\"7\"/></dict>"))},
	{"moved object uses a moved object", "k:a", LIST(K("a", PERS("<key>x</key><string ID=\"7\">t</string><key>y</key><dict ID=\"8\"><key>v</key><string IDREF=\"7\"/></dict>") )
	    K("b", "<key>w</key><dict IDREF=\"8\"/>")), LIST(K("b", "<key>w</key><dict><key>v</key><string>t</string></dict>"))},
	{"identifier by reference", "k:a", LIST(K("b", "<key>s</key><string ID=\"1\">a</string>") "<dict><key>CFBundleIdentifier</key><string IDREF=\"1\"/>" PERS("") "</dict>"),
	    LIST(K("b", "<key>s</key><string>a</string>"))},
	{"shared personalities stay whole", "p:C", LIST(K("a", "<key>IOKitPersonalities</key><dict ID=\"1\">" P("x", "C", "a") P("y", "D", "a") "</dict>")
	    K("b", "<key>IOKitPersonalities</key><dict IDREF=\"1\"/>")), NULL},
	{"shared personalities move", "k:a", LIST(K("a", "<key>IOKitPersonalities</key><dict ID=\"1\">" P("x", "C", "b") "</dict>")
	    K("b", "<key>IOKitPersonalities</key><dict IDREF=\"1\"/>")), LIST(K("b", PERS(P("x", "C", "b"))))},
	{"white space and comments", "k:a", "<!-- a - b -->\n\t<dict>\n <key>_PrelinkInfoDictionary</key> <array> " K("a", PERS("")) " <!--x-->\n</array></dict>\n",
	    "<!-- a - b -->\n\t<dict><key>_PrelinkInfoDictionary</key><array></array></dict>\n"},
	{"forward reference", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><string IDREF=\"7\"/><key>w</key><string ID=\"7\">t</string>")), NULL},
	{"reference to nothing", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><string IDREF=\"7\"/>")), NULL},
	{"reference to a holder", "k:a", LIST(K("a", PERS("")) "<dict ID=\"7\"><key>CFBundleIdentifier</key><string>b</string><key>u</key><dict IDREF=\"7\"/></dict>"), NULL},
	{"ID twice", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><string ID=\"7\">s</string><key>w</key><string ID=\"7\">t</string>")), NULL},
	{"ID in hex", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><string ID=\"0x7\">s</string>")), NULL},
	{"ID too big", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><string ID=\"9999999\">s</string>")), NULL},
	{"key twice", "k:a", LIST(K("a", PERS("") "<key>CFBundleIdentifier</key><string>c</string>")), NULL},
	{"identifier twice", "k:a", LIST(K("a", PERS("")) K("b", "") K("b", "")), NULL},
	{"entry without identifier", "k:a", LIST(K("a", PERS("")) "<dict/>"), NULL},
	{"wrong closing tag", "k:a", LIST(K("a", PERS("")) "<dict><key>CFBundleIdentifier</key><string>b</string></array>"), NULL},
	{"key without value", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key>")), NULL},
	{"unknown element", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><real>1.0</real>")), NULL},
	{"unknown entity", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><string>&quot;</string>")), NULL},
	{"space before the slash", "k:a", LIST(K("a", PERS("")) K("b", "<key>u</key><true />")), NULL},
	{"carriage return", "k:a", "<dict>\r<key>_PrelinkInfoDictionary</key><array>" K("a", PERS("")) "</array></dict>", NULL},
	{"text after the end", "k:a", LIST(K("a", PERS(""))) "<dict/>", NULL},
	{"no list", "k:a", "<dict><key>x</key><array/></dict>", NULL},
	{"list twice", "k:a", "<dict><key>_PrelinkInfoDictionary</key><array/><key>_PrelinkInfoDictionary</key><array/></dict>", NULL},
	{"not a dictionary", "k:a", "<array/>", NULL},
	{"empty", "k:a", "", NULL},
};

static size_t
trimmed(const char *in, size_t len, const char *go, char **out)
{
	*out = malloc(len);
	memcpy(*out, in, len);
	return kc_trim_prelink_info(*out, len, listed, (void *)(uintptr_t)go);
}

static uint32_t
rnd(void)
{
	static uint64_t x = 88172645463325252ull;
	x ^= x << 13;
	x ^= x >> 7;
	x ^= x << 17;
	return (uint32_t)(x >> 16);
}

static void
fuzz(const char *in, size_t len, long rounds)
{
	static const char *const bits[] = {"<", ">", "/", "\"", " ", "&", "<dict>", "</dict>", "<array>", "</array>", " ID=\"7\"", "<string IDREF=\"7\"/>", "<key>", "</key>",
	    "<string>", "</string>", "<true/>", "<!--", "-->", "<?", "?>", "<plist>", "</plist>", "7", "8", "\n", "<dict/>", "a", "b"};
	static const char *const go[] = {"", "k:*", "p:*", "y:*", "k:* l:* p:* y:*", "y:* w:*", "l:* k:b", "k:a p:C"};

	for (long i = 0; i < rounds; i++) {
		size_t n = len, cap = len + 200;
		char *t = malloc(cap), *again;
		memcpy(t, in, len);
		for (uint32_t edits = 1 + rnd() % 3; edits-- > 0 && n > 1;) {
			const char *bit = bits[rnd() % (sizeof(bits) / sizeof(bits[0]))];
			size_t at = rnd() % n, cut = rnd() % 3 == 0 ? rnd() % (n - at) : rnd() % 9, add = rnd() % 3 == 0 ? 0 : strlen(bit);
			if (at + cut > n - 1)
				cut = n - 1 - at;
			memmove(t + at + add, t + at + cut, n - at - cut);
			memcpy(t + at, bit, add);
			n += add - cut;
		}
		t = realloc(t, n);
		const char *g = go[rnd() % (sizeof(go) / sizeof(go[0]))];
		char *before = malloc(n);
		again = malloc(n);
		memcpy(before, t, n);
		const char *nul = memchr(t, 0, n);
		size_t text = nul != NULL ? (size_t)(nul - t) : n, left = kc_trim_prelink_info(t, n, listed, (void *)(uintptr_t)g);
		int bad = left > text;
		if (left < text) {
			memcpy(again, t, n);
			bad = t[left] != 0 || kc_trim_prelink_info(again, n, NULL, NULL) != left || memcmp(again, t, n) != 0;
		}
		if (bad) {
			fprintf(stderr, "fuzz: %zu -> %zu with '%s'\n%.*s\n", text, left, g, (int)n, before);
			abort();
		}
		free(again);
		free(before);
		free(t);
	}
}

int
main(int argc, char **argv)
{
	long rounds = argc > 1 ? atol(argv[1]) : 20000;
	size_t n = sizeof(cases) / sizeof(cases[0]), failed = 0, cuts = 0;
	char *out;

	for (size_t i = 0; i < n; i++) {
		const char *want = cases[i].out != NULL ? cases[i].out : cases[i].in;
		size_t len = strlen(cases[i].in), got = trimmed(cases[i].in, len + 1, cases[i].go, &out), ok = got == strlen(want) && strcmp(out, want) == 0;
		if (!ok) {
			printf("FAILED %s\n  want %s\n  got  %s\n", cases[i].name, want, out);
			failed++;
		}
		free(out);
		size_t end = len;
		while (end > 7 && memcmp(cases[i].in + end - 7, "</dict>", 7) != 0)
			end--;
		for (size_t cut = 0; cut < end; cut++) {
			char *part = malloc(cut + 1);
			memcpy(part, cases[i].in, cut);
			part[cut] = 0;
			got = trimmed(part, cut + 1, cases[i].go, &out);
			if (got != cut || memcmp(part, out, cut + 1) != 0) {
				printf("FAILED %s cut at %zu\n", cases[i].name, cut);
				failed++;
			}
			cuts++;
			free(part);
			free(out);
		}
		got = trimmed(cases[i].in, len, cases[i].go, &out);
		if (len > 0 && (got != len || memcmp(out, cases[i].in, len) != 0)) {
			printf("FAILED %s without its NUL\n", cases[i].name);
			failed++;
		}
		free(out);
		fuzz(cases[i].in, len + 1, rounds);
	}
	for (int a = 2; a < argc; a++) {
		FILE *f = fopen(argv[a], "rb");
		char *in = malloc(1 << 24);
		size_t len = f != NULL ? fread(in, 1, 1 << 24, f) : 0;
		if (len > 0)
			fuzz(in, len, rounds);
		if (f != NULL)
			fclose(f);
		free(in);
	}
	printf("%zu cases, %zu cut texts, %ld mutations each, %zu failed\n", n, cuts, rounds, failed);
	return failed != 0;
}
