/*
 * uvm-hand: a hand and an eye in an Intel guest that has no mouse, no keyboard and no window program of ours yet. macOS 10.13 and later.
 *   uvm-hand windows               the windows on the screen, front to back: ID LAYER X Y WIDTH HEIGHT PROGRAM
 *   uvm-hand wait SECONDS PROGRAM  until PROGRAM, or one of several as "A|B", has a window; "there after S s", or status 1
 *   uvm-hand click X Y             a click at that point; move X Y only goes there
 *   uvm-hand key CODE [COMMAND]    a key by its number (36 is Return), with the command key if a second word is there
 *   uvm-hand type TEXT             that text, a letter at a time
 *   uvm-hand drivers               the kernel's drivers in the order of their loading, with a * at those that weren't in its own file
 */
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

typedef const void *ref;
struct point { double x, y; };
struct rect { struct point at, size; };
extern ref CFArrayGetValueAtIndex(ref array, long i), CFDictionaryGetValue(ref dictionary, ref key), CFStringCreateWithCString(ref allocator, const char *s, uint32_t encoding);
extern long CFArrayGetCount(ref array);
extern unsigned char CFStringGetCString(ref s, char *to, long size, uint32_t encoding), CFNumberGetValue(ref number, long type, void *to);
extern ref CGWindowListCopyWindowInfo(uint32_t options, uint32_t window);
extern bool CGRectMakeWithDictionaryRepresentation(ref dictionary, struct rect *to);
extern ref CGEventCreateMouseEvent(ref source, uint32_t type, struct point at, uint32_t button), CGEventCreateKeyboardEvent(ref source, uint16_t key, bool down);
extern void CGEventPost(uint32_t tap, ref event), CGEventSetFlags(ref event, uint64_t flags), CGEventKeyboardSetUnicodeString(ref event, unsigned long n, const uint16_t *text);

extern ref OSKextCopyLoadedKextInfo(ref identifiers, ref keys);
extern long CFDictionaryGetCount(ref dictionary);
extern void CFDictionaryGetKeysAndValues(ref dictionary, ref *keys, ref *values);
extern unsigned char CFBooleanGetValue(ref b);

enum { UTF8 = 0x08000100, INT32 = 3, ON_SCREEN = 1, MOVED = 5, DOWN = 1, UP = 2, COMMAND = 1 << 20 };

static double
now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return ((double)t.tv_sec + (double)t.tv_nsec / 1e9);
}

static ref
key(const char *name)
{
	return (CFStringCreateWithCString(NULL, name, UTF8));
}

static bool
among(const char *name, const char *several)
{
	size_t n = strlen(name);

	for (const char *s = several; s != NULL; s = strchr(s, '|') != NULL ? strchr(s, '|') + 1 : NULL)
		if (strncmp(s, name, n) == 0 && (s[n] == '|' || s[n] == '\0'))
			return (true);
	return (false);
}

/* Whether PROGRAM has a window of a program's kind, or any with ANY; lists all with NULL. */
static bool
windows(const char *program, bool any)
{
	ref all = CGWindowListCopyWindowInfo(ON_SCREEN, 0), number = key("kCGWindowNumber"), layer = key("kCGWindowLayer"), owner = key("kCGWindowOwnerName"), bounds = key("kCGWindowBounds");
	bool found = false;

	for (long i = 0; all != NULL && i < CFArrayGetCount(all); i++) {
		ref w = CFArrayGetValueAtIndex(all, i), o = CFDictionaryGetValue(w, owner), b = CFDictionaryGetValue(w, bounds);
		struct rect r = { { 0, 0 }, { 0, 0 } };
		int32_t n = 0, l = 0;
		char name[128] = "?";
		CFNumberGetValue(CFDictionaryGetValue(w, number), INT32, &n);
		CFNumberGetValue(CFDictionaryGetValue(w, layer), INT32, &l);
		if (o != NULL)
			CFStringGetCString(o, name, sizeof(name), UTF8);
		if (b != NULL)
			CGRectMakeWithDictionaryRepresentation(b, &r);
		if (program == NULL)
			printf("%d %d %.0f %.0f %.0f %.0f %s\n", n, l, r.at.x, r.at.y, r.size.x, r.size.y, name);
		else
			found |= among(name, program) && (any || l == 0) && r.size.x > 100 && r.size.y > 60 && printf("%s ", name) > 0;
	}
	return (found);
}

/* A look in a process of its own, as asking a window server that isn't there yet can end or hold the one that asks. */
static bool
look(const char *program, bool any)
{
	int status = 0;
	pid_t p = fork();

	if (p == 0) {
		alarm(5);
		bool there = windows(program, any);
		fflush(stdout);
		_exit(there ? 0 : 1);
	}
	return (p > 0 && waitpid(p, &status, 0) == p && WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static void
drivers(void)
{
	ref all = OSKextCopyLoadedKextInfo(NULL, NULL), tag = key("OSBundleLoadTag"), prelinked = key("OSBundlePrelinked");
	long n = all != NULL ? CFDictionaryGetCount(all) : 0, most = 0;
	ref *names = calloc((size_t)n + 1, sizeof(*names)), *about = calloc((size_t)n + 1, sizeof(*about));

	if (n > 0)
		CFDictionaryGetKeysAndValues(all, names, about);
	for (long want = 0; want <= most; want++)
		for (long i = 0; i < n; i++) {
			int32_t t = 0;
			char name[200] = "?";
			ref number = CFDictionaryGetValue(about[i], tag), p = CFDictionaryGetValue(about[i], prelinked);
			if (number != NULL)
				CFNumberGetValue(number, INT32, &t);
			most = t > most ? t : most;
			if (t != want)
				continue;
			CFStringGetCString(names[i], name, sizeof(name), UTF8);
			printf("%d%s %s\n", t, p != NULL && CFBooleanGetValue(p) ? "" : "*", name);
		}
}

static void
post(ref event, uint64_t flags)
{
	CGEventSetFlags(event, flags);
	CGEventPost(0, event);
	usleep(30000);
}

int
main(int argc, char **argv)
{
	const char *what = argc > 1 ? argv[1] : "";

	if (strcmp(what, "windows") == 0) {
		windows(NULL, false);
	} else if (strcmp(what, "drivers") == 0) {
		drivers();
	} else if ((strcmp(what, "wait") == 0 || strcmp(what, "any") == 0) && argc == 4) {
		double began = now();
		while (!look(argv[3], what[0] == 'a')) {
			if (now() - began > atof(argv[2]))
				return (printf("no window of %s after %s s\n", argv[3], argv[2]), 1);
			usleep(100000);
		}
		printf("there after %.1f s\n", now() - began);
	} else if ((strcmp(what, "click") == 0 || strcmp(what, "move") == 0) && argc == 4) {
		struct point at = { atof(argv[2]), atof(argv[3]) };
		post(CGEventCreateMouseEvent(NULL, MOVED, at, 0), 0);
		if (what[0] == 'c') {
			post(CGEventCreateMouseEvent(NULL, DOWN, at, 0), 0);
			post(CGEventCreateMouseEvent(NULL, UP, at, 0), 0);
		}
	} else if (strcmp(what, "key") == 0 && argc > 2) {
		for (int down = 1; down >= 0; down--)
			post(CGEventCreateKeyboardEvent(NULL, (uint16_t)atoi(argv[2]), down), argc > 3 ? COMMAND : 0);
	} else if (strcmp(what, "type") == 0 && argc == 3) {
		for (const char *c = argv[2]; *c != '\0'; c++) {
			uint16_t letter = (uint8_t)*c;
			for (int down = 1; down >= 0; down--) {
				ref e = CGEventCreateKeyboardEvent(NULL, 0, down);
				CGEventKeyboardSetUnicodeString(e, 1, &letter);
				post(e, 0);
			}
		}
	} else {
		fprintf(stderr, "usage: uvm-hand windows | wait SECONDS PROGRAM | any SECONDS PROGRAM | click X Y | move X Y | key CODE [COMMAND] | type TEXT | drivers\n");
		return (2);
	}
	return (0);
}
