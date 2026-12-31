/*
 * uvm-apps: opens each app that an Intel macOS 10.7 to 10.15 brings, one after the other, and says of each in a line of JSON whether it lives, shows a window, draws and takes a key.
 *   uvm-apps list [FOLDER...]                      the apps, a line "UVM-APP {...}" each
 *   uvm-apps test [-open] [-hold] [-jobs FILE] [-done FILE] [-only FILE] [-limit SECONDS]
 * -open asks the user's session to open an app, as a click in the Dock does; without it the program itself is started, as a recovery does. FILE of
 * -done has a path in each line that is left out, that of -only paths or names of the only ones. An app that fails keeps its window for 6 s, for a picture from outside; with -hold each does.
 * Jobs: "app NAME", then lines of
 *   needs WORDS          what a VM lacks, for the line of an app that doesn't open
 *   not WORDS            why it isn't opened at all
 *   write PATH TEXT      a file, before the app is opened (\n is a new line); with PATH opens it with the app
 *   type TEXT            key NAME [command] [shift]      click X Y, from the window's corner      wait SECONDS
 *   copy                 all of the window's text to the clipboard; plain copies only what is chosen
 *   see TEXT             the clipboard has it within 10 s, copied anew each second      file PATH TEXT  the file has it within 10 s
 * It changes nothing in an app.
 */
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

typedef const void *ref;
struct point { double x, y; };
struct rect { struct point at, size; };
struct psn { uint32_t high, low; };
extern ref CFArrayGetValueAtIndex(ref array, long i), CFDictionaryGetValue(ref dictionary, ref key), CFStringCreateWithCString(ref allocator, const char *s, uint32_t encoding);
extern long CFArrayGetCount(ref array), CFDataGetLength(ref data), CFGetTypeID(ref o), CFStringGetTypeID(void), CFBooleanGetTypeID(void), CFNumberGetTypeID(void);
extern const uint8_t *CFDataGetBytePtr(ref data);
extern unsigned char CFStringGetCString(ref s, char *to, long size, uint32_t encoding), CFNumberGetValue(ref number, long type, void *to), CFBooleanGetValue(ref b);
extern int32_t CFStringGetIntValue(ref s);
extern void CFRelease(ref o);
extern ref CFURLCreateFromFileSystemRepresentation(ref allocator, const uint8_t *path, long length, unsigned char folder), CFBundleCopyInfoDictionaryInDirectory(ref url);
extern ref CGWindowListCopyWindowInfo(uint32_t options, uint32_t window), CGWindowListCreateImage(struct rect r, uint32_t list, uint32_t window, uint32_t image);
extern const struct rect CGRectNull;
extern bool CGRectMakeWithDictionaryRepresentation(ref dictionary, struct rect *to);
extern size_t CGImageGetWidth(ref image), CGImageGetHeight(ref image);
extern ref CGColorSpaceCreateDeviceRGB(void), CGBitmapContextCreate(void *data, size_t w, size_t h, size_t bits, size_t row, ref space, uint32_t info);
extern void CGContextDrawImage(ref context, struct rect r, ref image), CGContextRelease(ref context), CGColorSpaceRelease(ref space), CGImageRelease(ref image);
extern ref CGEventCreateMouseEvent(ref source, uint32_t type, struct point at, uint32_t button), CGEventCreateKeyboardEvent(ref source, uint16_t key, bool down);
extern void CGEventPost(uint32_t tap, ref event), CGEventSetFlags(ref event, uint64_t flags), CGEventKeyboardSetUnicodeString(ref event, unsigned long n, const uint16_t *text);
extern kern_return_t mach_vm_read_overwrite(mach_port_t task, uint64_t from, uint64_t size, uint64_t to, uint64_t *got);
extern int proc_listpids(uint32_t type, uint32_t info, void *to, int size), proc_pidpath(int pid, void *to, uint32_t size), proc_regionfilename(int pid, uint64_t at, void *to, uint32_t size);

enum { UTF8 = 0x08000100, INT32 = 3, FLOAT64 = 13, ON_SCREEN = 1, NOT_THE_DESK = 16, THIS_WINDOW = 8, NO_SHADOW = 1, MOVED = 5, DOWN = 1, UP = 2, SHIFT = 1 << 17, COMMAND = 1 << 20, ENOUGH = 8 };

struct app { char path[1024], name[200], id[200], version[80], program[1024]; bool hidden; };
struct found { uint32_t window; struct rect at; int windows, colors; double black; };

static bool by_open, hold;
static int limit = 40;
static volatile sig_atomic_t froze;
static volatile pid_t trying;
static const char *jobs;

static double
now(void)
{
	struct timeval t;

	gettimeofday(&t, NULL);
	return ((double)t.tv_sec + (double)t.tv_usec / 1e6);
}

static void
rest(double seconds)
{
	usleep((useconds_t)(seconds * 1e6));
}

static ref
key(const char *name)
{
	return (CFStringCreateWithCString(NULL, name, UTF8));
}

static void
text_of(ref dictionary, const char *name, char *to, size_t size)
{
	ref k = key(name), v = CFDictionaryGetValue(dictionary, k);

	to[0] = '\0';
	if (v != NULL && CFGetTypeID(v) == CFStringGetTypeID())
		CFStringGetCString(v, to, (long)size, UTF8);
	CFRelease(k);
}

static bool
yes(ref dictionary, const char *name)
{
	ref k = key(name), v = CFDictionaryGetValue(dictionary, k);
	int32_t n = 0;

	CFRelease(k);
	if (v == NULL)
		return (false);
	if (CFGetTypeID(v) == CFBooleanGetTypeID())
		return (CFBooleanGetValue(v));
	if (CFGetTypeID(v) == CFNumberGetTypeID())
		return (CFNumberGetValue(v, INT32, &n) && n != 0);
	return (CFGetTypeID(v) == CFStringGetTypeID() && CFStringGetIntValue(v) != 0);
}

/* Each line twice, as the kernel writes its own into the middle of ours at times. collect takes the first whole one. A line of JSON: "s" a text, "i" a number, "b" yes or no, "" the end. */
static void
line(const char *first, ...)
{
	char out[8192] = "UVM-APP {";
	size_t n = strlen(out);
	va_list a;

	va_start(a, first);
	for (const char *kind = first; kind[0] != '\0'; kind = va_arg(a, const char *)) {
		const char *name = va_arg(a, const char *);
		n += (size_t)snprintf(out + n, sizeof(out) - n, "%s\"%s\":", out[n - 1] == '{' ? "" : ",", name);
		if (kind[0] == 's') {
			out[n++] = '"';
			for (const char *s = va_arg(a, const char *); *s != '\0' && n < sizeof(out) - 300; s++) {
				if (*s == '"' || *s == '\\')
					out[n++] = '\\';
				out[n++] = (uint8_t)*s < 32 ? ' ' : *s;
			}
			out[n++] = '"';
			out[n] = '\0';
		} else {
			int v = va_arg(a, int);
			n += (size_t)(kind[0] == 'b' ? snprintf(out + n, sizeof(out) - n, "%s", v ? "true" : "false") : snprintf(out + n, sizeof(out) - n, "%d", v));
		}
	}
	va_end(a);
	printf("%s}\n", out);
	fflush(stdout);
	rest(0.05);
	printf("%s}\n", out);
	fflush(stdout);
}

static bool
read_app(const char *path, struct app *a)
{
	ref url = CFURLCreateFromFileSystemRepresentation(NULL, (const uint8_t *)path, (long)strlen(path), 1), info = url != NULL ? CFBundleCopyInfoDictionaryInDirectory(url) : NULL;
	char program[200];

	memset(a, 0, sizeof(*a));
	if (info == NULL)
		return (false);
	snprintf(a->path, sizeof(a->path), "%s", path);
	snprintf(a->name, sizeof(a->name), "%s", strrchr(path, '/') + 1);
	a->name[strlen(a->name) - 4] = '\0';
	text_of(info, "CFBundleIdentifier", a->id, sizeof(a->id));
	text_of(info, "CFBundleShortVersionString", a->version, sizeof(a->version));
	text_of(info, "CFBundleExecutable", program, sizeof(program));
	a->hidden = yes(info, "LSBackgroundOnly") || yes(info, "LSUIElement") || yes(info, "NSBGOnly") || yes(info, "NSUIElement");
	snprintf(a->program, sizeof(a->program), "%s/Contents/MacOS/%s", path, program);
	return (program[0] != '\0');
}

static int
apps_in(const char *folder, int depth, struct app *to, int n, int most)
{
	struct dirent **names;
	int count = scandir(folder, &names, NULL, alphasort);
	char path[1024];
	struct stat st;

	for (int i = 0; i < count; i++) {
		size_t l = strlen(names[i]->d_name);
		snprintf(path, sizeof(path), "%s/%s", folder, names[i]->d_name);
		if (n < most && l > 4 && strcmp(names[i]->d_name + l - 4, ".app") == 0)
			n += read_app(path, &to[n]);
		else if (depth > 0 && names[i]->d_name[0] != '.' && stat(path, &st) == 0 && S_ISDIR(st.st_mode))
			n = apps_in(path, depth - 1, to, n, most);
		free(names[i]);
	}
	return (n);
}

static bool
has_line(const char *file, const char *text)
{
	char l[1100];
	FILE *f = file != NULL ? fopen(file, "r") : NULL;
	bool there = false;

	while (f != NULL && !there && fgets(l, sizeof(l), f) != NULL) {
		l[strcspn(l, "\n")] = '\0';
		there = strcmp(l, text) == 0;
	}
	if (f != NULL)
		fclose(f);
	return (there);
}

/* These end the session, change a disk or cover the screen for whatever comes after them. */
static bool
risky(const char *name)
{
	static const char *const all[] = { "Migration Assistant", "Setup Assistant", "Erase Assistant", "ScreenSaverEngine", "loginwindow", "Installer Progress", "Recovery Assistant", "Language Chooser" };

	for (size_t i = 0; i < sizeof(all) / sizeof(*all); i++)
		if (strcmp(name, all[i]) == 0)
			return (true);
	return (false);
}

static pid_t
running(const char *program)
{
	static int all[8192];
	char path[4096];
	int n = proc_listpids(1, 0, all, sizeof(all)) / (int)sizeof(*all);

	for (int i = 0; i < n; i++)
		if (all[i] > 0 && proc_pidpath(all[i], path, sizeof(path)) > 0 && strcmp(path, program) == 0)
			return (all[i]);
	return (0);
}

/* How a child of ours ended, in words; false as long as it lives. */
static bool
ended(pid_t p, char *how, size_t size)
{
	int status;

	if (by_open) {
		snprintf(how, size, "ended by itself");
		return (kill(p, 0) != 0 && errno == ESRCH);
	}
	if (waitpid(p, &status, WNOHANG) != p)
		return (kill(p, 0) != 0 && errno == ESRCH);
	if (WIFSIGNALED(status))
		snprintf(how, size, "crashed, signal %d", WTERMSIG(status));
	else
		snprintf(how, size, "ended by itself, status %d", WEXITSTATUS(status));
	return (true);
}

static int
colors(ref image, double *black)
{
	size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image), dark = 0;
	uint32_t *pixels = calloc(w * h + 1, 4);
	static uint8_t seen[32768];
	ref space = CGColorSpaceCreateDeviceRGB(), to = pixels != NULL ? CGBitmapContextCreate(pixels, w, h, 8, w * 4, space, 1) : NULL;
	int n = 0;

	memset(seen, 0, sizeof(seen));
	if (to != NULL) {
		CGContextDrawImage(to, (struct rect){ { 0, 0 }, { (double)w, (double)h } }, image);
		CGContextRelease(to);
	}
	for (size_t i = 0; pixels != NULL && i < w * h; i++) {
		uint32_t v = pixels[i], kind = (v >> 3 & 31) | (v >> 11 & 31) << 5 | (v >> 19 & 31) << 10;
		if (v >> 24 < 8)
			continue;
		dark += (v & 0xffffff) == 0;
		n += !seen[kind];
		seen[kind] = 1;
	}
	*black = w * h != 0 ? (double)dark / (double)(w * h) : 0;
	free(pixels);
	CGColorSpaceRelease(space);
	return (n);
}

/* The largest window of a process on the screen. */
static bool
window_of(pid_t p, struct found *f)
{
	ref all = CGWindowListCopyWindowInfo(ON_SCREEN | NOT_THE_DESK, 0), number = key("kCGWindowNumber"), layer = key("kCGWindowLayer"), owner = key("kCGWindowOwnerPID"), bounds = key("kCGWindowBounds"),
	    alpha = key("kCGWindowAlpha");
	double most = 0;

	f->windows = 0;
	for (long i = 0; all != NULL && i < CFArrayGetCount(all); i++) {
		ref w = CFArrayGetValueAtIndex(all, i), b = CFDictionaryGetValue(w, bounds);
		struct rect r = { { 0, 0 }, { 0, 0 } };
		int32_t n = 0, l = 0, o = 0;
		double clear = 1;
		CFNumberGetValue(CFDictionaryGetValue(w, number), INT32, &n);
		CFNumberGetValue(CFDictionaryGetValue(w, layer), INT32, &l);
		CFNumberGetValue(CFDictionaryGetValue(w, owner), INT32, &o);
		if (CFDictionaryGetValue(w, alpha) != NULL)
			CFNumberGetValue(CFDictionaryGetValue(w, alpha), FLOAT64, &clear);
		if (b != NULL)
			CGRectMakeWithDictionaryRepresentation(b, &r);
		if (o != p || l < 0 || l == 24 || l == 25 || clear < 0.1 || r.size.x < 60 || r.size.y < 40)
			continue;
		f->windows++;
		if (r.size.x * r.size.y > most) {
			most = r.size.x * r.size.y;
			f->window = (uint32_t)n;
			f->at = r;
		}
	}
	if (all != NULL)
		CFRelease(all);
	return (f->windows > 0);
}

static void
look_at(struct found *f)
{
	ref image = CGWindowListCreateImage(CGRectNull, THIS_WINDOW, f->window, NO_SHADOW);

	f->colors = -1;
	if (image != NULL) {
		f->colors = colors(image, &f->black);
		CGImageRelease(image);
	}
}

static void
post(ref event, uint64_t flags)
{
	CGEventSetFlags(event, flags);
	CGEventPost(0, event);
	CFRelease(event);
	rest(0.03);
}

static void
press(uint16_t code, uint64_t flags)
{
	for (int down = 1; down >= 0; down--)
		post(CGEventCreateKeyboardEvent(NULL, code, down), flags);
}

static void
type(const char *text)
{
	for (const char *c = text; *c != '\0'; c++) {
		uint16_t letter = (uint8_t)*c;
		if (c[0] == '\\' && c[1] == 'n') {
			press(36, 0);
			c++;
			continue;
		}
		for (int down = 1; down >= 0; down--) {
			ref e = CGEventCreateKeyboardEvent(NULL, 0, down);
			CGEventKeyboardSetUnicodeString(e, 1, &letter);
			post(e, 0);
		}
	}
}

static void
click(double x, double y)
{
	struct point at = { x, y };

	post(CGEventCreateMouseEvent(NULL, MOVED, at, 0), 0);
	post(CGEventCreateMouseEvent(NULL, DOWN, at, 0), 0);
	post(CGEventCreateMouseEvent(NULL, UP, at, 0), 0);
}

static void *
call(const char *name)
{
	static void *all;

	if (all == NULL)
		all = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY);
	return (all != NULL ? dlsym(all, name) : NULL);
}

static bool
psn_of(pid_t p, struct psn *to)
{
	int32_t (*get)(pid_t, struct psn *) = (int32_t (*)(pid_t, struct psn *))call("GetProcessForPID");

	return (get != NULL && get(p, to) == 0);
}

static void
to_front(pid_t p)
{
	int32_t (*front)(const struct psn *) = (int32_t (*)(const struct psn *))call("SetFrontProcess");
	struct psn n;

	if (front != NULL && psn_of(p, &n))
		front(&n);
	rest(0.2);
}

/* What the window server itself says of a program that doesn't take its events, as the list for ending programs shows it. */
static bool
stuck_now(pid_t p)
{
	bool (*unresponsive)(int, const struct psn *) = (bool (*)(int, const struct psn *))call("CGSEventIsAppUnresponsive");
	int (*connection)(void) = (int (*)(void))call("_CGSDefaultConnection");
	struct psn n;

	return (unresponsive != NULL && connection != NULL && psn_of(p, &n) && unresponsive(connection(), &n));
}

/* A slow start isn't a hang: only what stays so for 10 s. */
static bool
stuck(pid_t p)
{
	for (int i = 0; i < 20; i++, rest(0.5))
		if (!stuck_now(p))
			return (false);
	return (true);
}

static bool
clipboard_has(const char *text)
{
	int32_t (*create)(ref, ref *) = (int32_t (*)(ref, ref *))call("PasteboardCreate"), (*identifier)(ref, unsigned long, void **) = (int32_t (*)(ref, unsigned long, void **))call("PasteboardGetItemIdentifier"),
	    (*copy)(ref, void *, ref, ref *) = (int32_t (*)(ref, void *, ref, ref *))call("PasteboardCopyItemFlavorData");
	uint32_t (*fresh)(ref) = (uint32_t (*)(ref))call("PasteboardSynchronize");
	static const char *const kinds[] = { "public.utf8-plain-text", "public.utf16-plain-text", "com.apple.traditional-mac-plain-text" };
	static ref board;
	void *item = NULL;
	bool there = false;

	if (create == NULL || identifier == NULL || copy == NULL || fresh == NULL || (board == NULL && create(key("com.apple.pasteboard.clipboard"), &board) != 0))
		return (false);
	fresh(board);
	if (identifier(board, 1, &item) != 0)
		return (false);
	for (int i = 0; i < 3 && !there; i++) {
		ref data = NULL;
		if (copy(board, item, key(kinds[i]), &data) != 0 || data == NULL)
			continue;
		const uint8_t *from = CFDataGetBytePtr(data);
		size_t n = (size_t)CFDataGetLength(data), l = 0;
		char *plain = calloc(n + 1, 1);
		for (size_t k = 0; plain != NULL && k < n; k++)
			if (from[k] != 0)
				plain[l++] = (char)from[k];
		there = plain != NULL && strstr(plain, text) != NULL;
		free(plain);
		CFRelease(data);
	}
	return (there);
}

static bool
file_has(const char *path, const char *text)
{
	char held[65536];
	int f = open(path, O_RDONLY);
	ssize_t n = f >= 0 ? read(f, held, sizeof(held) - 1) : -1;

	if (f >= 0)
		close(f);
	if (n < 0)
		return (false);
	held[n] = '\0';
	return (strstr(held, text) != NULL);
}

/* The job's lines of an app, one string with a new line after each; NULL if it has none. */
static char *
job_of(const char *name)
{
	FILE *f = jobs != NULL ? fopen(jobs, "r") : NULL;
	char l[1024], *all = NULL;
	size_t n = 0;
	bool mine = false;

	while (f != NULL && fgets(l, sizeof(l), f) != NULL) {
		l[strcspn(l, "\n")] = '\0';
		if (l[0] == '#' || l[0] == '\0')
			continue;
		if (strncmp(l, "app ", 4) == 0) {
			mine = strcmp(l + 4, name) == 0;
			continue;
		}
		if (!mine)
			continue;
		all = realloc(all, n + strlen(l) + 2);
		n += (size_t)sprintf(all + n, "%s\n", l);
	}
	if (f != NULL)
		fclose(f);
	return (all);
}

/* The first line of a job that begins with WORD, without it. */
static bool
step_of(const char *job, const char *word, char *to, size_t size)
{
	size_t l = strlen(word);

	for (const char *s = job; s != NULL && *s != '\0'; s = strchr(s, '\n') + 1)
		if (strncmp(s, word, l) == 0 && s[l] == ' ') {
			snprintf(to, size, "%.*s", (int)strcspn(s + l + 1, "\n"), s + l + 1);
			return (true);
		}
	return (false);
}

static void
write_file(char *what)
{
	char *text = strchr(what, ' ');
	int f;

	if (text == NULL)
		return;
	*text++ = '\0';
	unlink(what);
	f = open(what, O_WRONLY | O_CREAT | O_TRUNC, 0666);
	for (; f >= 0 && *text != '\0'; text++) {
		bool new = text[0] == '\\' && text[1] == 'n';
		if (write(f, new ? "\n" : text, 1) != 1)
			break;
		text += new;
	}
	if (f >= 0) {
		fchmod(f, 0666);
		close(f);
	}
}

static uint16_t
code_of(const char *name)
{
	static const struct { const char *name; uint16_t code; } all[] = { { "return", 36 }, { "escape", 53 }, { "tab", 48 }, { "space", 49 }, { "delete", 51 }, { "left", 123 }, { "right", 124 }, { "down", 125 }, { "up", 126 },
		{ "a", 0 }, { "s", 1 }, { "d", 2 }, { "c", 8 }, { "v", 9 }, { "q", 12 }, { "w", 13 }, { "r", 15 }, { "t", 17 }, { "n", 45 }, { "l", 37 }, { "g", 5 }, { "p", 35 }, { "i", 34 }, { "o", 31 }, { "k", 40 }, { "enter", 76 } };

	for (size_t i = 0; i < sizeof(all) / sizeof(*all); i++)
		if (strcmp(all[i].name, name) == 0)
			return (all[i].code);
	return ((uint16_t)atoi(name));
}

/* Runs a job; false with the step that didn't hold in WHY. */
static bool
work(char *job, pid_t p, struct found *f, char *why, size_t size)
{
	bool all = true, holds = true;
	char how[80], *next;

	for (char *s = job; holds && s != NULL && *s != '\0'; s = next) {
		next = strchr(s, '\n');
		*next++ = '\0';
		char *rest_of = strchr(s, ' ');
		if (rest_of != NULL)
			*rest_of++ = '\0';
		else
			rest_of = s + strlen(s);
		snprintf(why, size, "%s %s", s, rest_of);
		if (ended(p, how, sizeof(how))) {
			snprintf(why, size, "%s at %s", how, s);
			return (false);
		}
		if (strcmp(s, "type") == 0) {
			type(rest_of);
		} else if (strcmp(s, "key") == 0) {
			char name[20] = "";
			sscanf(rest_of, "%19s", name);
			press(code_of(name), (strstr(rest_of, " command") != NULL ? COMMAND : 0) | (strstr(rest_of, " shift") != NULL ? SHIFT : 0));
		} else if (strcmp(s, "click") == 0) {
			double x = 0, y = 0;
			sscanf(rest_of, "%lf %lf", &x, &y);
			window_of(p, f);
			click(f->at.at.x + x, f->at.at.y + y);
		} else if (strcmp(s, "wait") == 0) {
			rest(atof(rest_of));
		} else if (strcmp(s, "copy") == 0) {
			all = strcmp(rest_of, "plain") != 0;
		} else if (strcmp(s, "see") == 0) {
			holds = false;
			for (double since = now(); !holds && now() - since < 10;) {
				if (all)
					press(0, COMMAND);
				press(8, COMMAND);
				rest(1);
				holds = clipboard_has(rest_of);
			}
		} else if (strcmp(s, "file") == 0) {
			char *text = strchr(rest_of, ' ');
			if (text != NULL)
				*text++ = '\0';
			holds = false;
			for (double since = now(); text != NULL && !holds && now() - since < 10; rest(0.2))
				holds = file_has(rest_of, text);
		}
		rest(0.1);
	}
	return (holds);
}

static void
stop(pid_t p)
{
	char how[80];

	kill(p, SIGKILL);
	for (int i = 0; i < 50 && !ended(p, how, sizeof(how)); i++)
		rest(0.1);
}

/* A crash is noted here before macOS deals with it as it always does: a recovery's own reports go to a disk that can't be written. */
#pragma pack(push, 4)
struct fault { mach_msg_header_t head; mach_msg_body_t body; mach_msg_port_descriptor_t thread, task; NDR_record_t ndr; int32_t kind; uint32_t codes; int64_t code[2]; int32_t flavor; uint32_t words; x86_thread_state64_t at; char rest[1024]; };
struct answer { mach_msg_header_t head; NDR_record_t ndr; int32_t result; };
#pragma pack(pop)
static mach_port_t faults;
enum { FAULTS = EXC_MASK_BAD_ACCESS | EXC_MASK_BAD_INSTRUCTION | EXC_MASK_ARITHMETIC };

static void
say_place(mach_port_t task, uint64_t at)
{
	char file[1024] = "";
	Dl_info i;
	int pid = 0;

	pid_for_task(task, &pid);
	if (proc_regionfilename(pid, at, file, sizeof(file)) > 0 && strstr(file, "dyld_shared_cache") == NULL)
		printf("UVM-CRASH 0x%llx %s\n", (unsigned long long)at, file);
	else if (dladdr((void *)at, &i) != 0 && i.dli_fname != NULL)
		printf("UVM-CRASH 0x%llx %s + 0x%llx, %s + 0x%llx\n", (unsigned long long)at, i.dli_fname, (unsigned long long)(at - (uint64_t)i.dli_fbase), i.dli_sname != NULL ? i.dli_sname : "?",
		    (unsigned long long)(at - (uint64_t)i.dli_saddr));
	else
		printf("UVM-CRASH 0x%llx %s\n", (unsigned long long)at, file);
}

static void
say_fault(const struct fault *f)
{
	const uint64_t *r = (const uint64_t *)&f->at;
	mach_port_t task = f->task.name;
	uint64_t at = r[6], frame[2];
	uint64_t got;
	uint8_t code[32];

	printf("UVM-CRASH kind %d, codes 0x%llx 0x%llx\n", f->kind, (unsigned long long)f->code[0], (unsigned long long)f->code[1]);
	for (int i = 0; i < 18; i += 6)
		printf("UVM-CRASH %s 0x%llx 0x%llx 0x%llx 0x%llx 0x%llx 0x%llx\n", i == 0 ? "rax rbx rcx rdx rdi rsi" : i == 6 ? "rbp rsp r8 r9 r10 r11" : "r12 r13 r14 r15 rip flags", (unsigned long long)r[i],
		    (unsigned long long)r[i + 1], (unsigned long long)r[i + 2], (unsigned long long)r[i + 3], (unsigned long long)r[i + 4], (unsigned long long)r[i + 5]);
	if (mach_vm_read_overwrite(task, r[16] - 16, sizeof(code), (uint64_t)code, &got) == KERN_SUCCESS) {
		printf("UVM-CRASH code from rip-16:");
		for (size_t i = 0; i < sizeof(code); i++)
			printf(" %02x", code[i]);
		printf("\n");
	}
	say_place(task, r[16]);
	for (int i = 0; i < 14 && at != 0 && mach_vm_read_overwrite(task, at, sizeof(frame), (uint64_t)frame, &got) == KERN_SUCCESS && frame[1] != 0; i++) {
		say_place(task, frame[1]);
		if (frame[0] <= at)
			break;
		at = frame[0];
	}
	fflush(stdout);
}

static void *
faults_come(void *nothing)
{
	struct fault f;
	struct answer a;

	(void)nothing;
	while (mach_msg(&f.head, MACH_RCV_MSG, 0, sizeof(f), faults, 0, 0) == KERN_SUCCESS) {
		if (f.head.msgh_id == 2407 && f.flavor == x86_THREAD_STATE64) {
			say_fault(&f);
			mach_port_deallocate(mach_task_self(), f.thread.name);
			mach_port_deallocate(mach_task_self(), f.task.name);
		}
		memset(&a, 0, sizeof(a));
		a.head.msgh_bits = MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(f.head.msgh_bits), 0);
		a.head.msgh_size = sizeof(a);
		a.head.msgh_remote_port = f.head.msgh_remote_port;
		a.head.msgh_id = f.head.msgh_id + 100;
		a.ndr = NDR_record;
		a.result = KERN_FAILURE;
		mach_msg(&a.head, MACH_SEND_MSG, sizeof(a), 0, 0, 0, 0);
	}
	return (NULL);
}

/* What fork makes from here on tells us of its faults, until it is called with false. */
static void
hear(bool on)
{
	pthread_t t;

	if (faults == 0) {
		if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &faults) != KERN_SUCCESS || mach_port_insert_right(mach_task_self(), faults, faults, MACH_MSG_TYPE_MAKE_SEND) != KERN_SUCCESS ||
		    pthread_create(&t, NULL, faults_come, NULL) != 0)
			return;
	}
	task_set_exception_ports(mach_task_self(), FAULTS, on ? faults : 0, (int)(EXCEPTION_STATE_IDENTITY | MACH_EXCEPTION_CODES), x86_THREAD_STATE64);
}

static pid_t
begin(const struct app *a, const char *with)
{
	pid_t p;

	hear(!by_open);
	p = fork();
	if (p != 0)
		hear(false);
	if (p == 0) {
		int out = open("/private/var/tmp/uvm-app.txt", O_WRONLY | O_CREAT | O_TRUNC, 0666);
		dup2(out, 1);
		dup2(out, 2);
		setsid();
		if (by_open && with != NULL)
			execl("/usr/bin/open", "open", "-a", a->path, with, NULL);
		else if (by_open)
			execl("/usr/bin/open", "open", "-a", a->path, NULL);
		else
			execl(a->program, a->program, a->id[0] != '\0' || with == NULL ? with : "fault", a->id[0] != '\0' ? NULL : with, NULL);
		_exit(127);
	}
	return (p);
}

/* What a program without a window waits for, as macOS's own tool sees it. */
static void
say_sample(pid_t p)
{
	char order[200], l[400];
	FILE *f;
	int n = 0;

	snprintf(order, sizeof(order), "/usr/bin/sample %d 1 -mayDie -file /dev/stdout 2> /dev/null", (int)p);
	if (access("/usr/bin/sample", X_OK) != 0 || (f = popen(order, "r")) == NULL)
		return;
	while (n < 90 && fgets(l, sizeof(l), f) != NULL)
		if (strncmp(l, "    ", 4) == 0) {
			l[230] = '\0';
			printf("UVM-SAMPLE %s%s", l, strchr(l, '\n') != NULL ? "" : "\n");
			n++;
		}
	while (fgets(l, sizeof(l), f) != NULL)
		;
	pclose(f);
	fflush(stdout);
}

/* An app that stops the window server stops us too, in a call that waits for it. orders.sh, which is root, then looks at both, and the app goes. */
static void
frozen(int signal)
{
	(void)signal;
	froze = 1;
	(void)!write(1, "UVM-APPS frozen\n", 16);
	close(open("/private/var/tmp/uvm-frozen", O_WRONLY | O_CREAT, 0666));
	sleep(25);
	if (trying > 0)
		kill(trying, SIGKILL);
}

static void
one(const struct app *a)
{
	char *job = job_of(a->name), how[200] = "", needs[200] = "", with[1024], file[1024];
	struct found f = { 0 };
	bool named = step_of(job, "with", with, sizeof(with)), quits = false, holds;
	double began, there = 0, drawn = 0;
	const char *verdict = NULL;
	pid_t p;

	step_of(job, "needs", needs, sizeof(needs));
	if (step_of(job, "not", needs, sizeof(needs))) {
		line("s", "name", a->name, "s", "path", a->path, "s", "version", a->version, "s", "verdict", "not opened", "s", "needs", needs, "");
		return;
	}
	if (step_of(job, "write", file, sizeof(file)))
		write_file(file);
	if (by_open && (p = running(a->program)) != 0)
		stop(p);
	froze = 0;
	trying = 0;
	signal(SIGALRM, frozen);
	alarm(150);
	began = now();
	p = begin(a, named ? with : NULL);
	if (by_open) {
		int status = 0;
		pid_t opener = p;
		for (int tries = 0; p == opener && tries < 5; tries++) {
			waitpid(opener, &status, 0);
			for (double since = now(); p == opener && now() - since < 6; rest(0.02))
				if ((p = running(a->program)) == 0)
					p = opener;
			if (p == opener && status != 0)
				p = opener = begin(a, named ? with : NULL);
			else if (p == opener)
				break;
		}
		if (p == opener) {
			line("s", "name", a->name, "s", "path", a->path, "s", "version", a->version, "s", "verdict", "doesn't start", "s", "needs", needs, "");
			return;
		}
	}
	trying = p;
	while (now() - began < limit) {
		if (ended(p, how, sizeof(how))) {
			verdict = how;
			break;
		}
		if (window_of(p, &f)) {
			if (there == 0)
				there = now();
			look_at(&f);
			if (f.colors >= ENOUGH) {
				drawn = now();
				break;
			}
		}
		rest(0.05);
	}
	if (verdict == NULL && drawn != 0) {
		if (hold)
			printf("UVM-LOOK\n");
		rest(hold ? 7 : 1.5);
		if (ended(p, how, sizeof(how)))
			verdict = how;
		else if (stuck(p))
			verdict = "hangs";
	} else if (verdict == NULL) {
		verdict = stuck(p) ? "hangs" : there == 0 ? "no window" : f.colors < 0 ? "no picture given" : "draws nothing";
	}
	if (verdict == NULL && job != NULL && (step_of(job, "see", file, sizeof(file)) || step_of(job, "file", file, sizeof(file)))) {
		to_front(p);
		double since = now();
		holds = work(job, p, &f, how, sizeof(how));
		line("s", "name", a->name, "s", "path", a->path, "s", "version", a->version, "s", "test", "job", "s", "verdict", holds ? "does its job" : "doesn't do its job", "i", "ms", (int)((now() - since) * 1000), "s", "note",
		    holds ? "" : how, "");
		if (!holds)
			rest(6);
		if (ended(p, how, sizeof(how)))
			verdict = how;
		else if (stuck(p))
			verdict = "hangs";
	}
	if (verdict == NULL) {
		to_front(p);
		press(12, COMMAND);
		for (double since = now(); !quits && now() - since < 6; rest(0.05))
			quits = ended(p, how, sizeof(how));
		if (!quits && stuck(p))
			verdict = "hangs";
	}
	alarm(0);
	if (froze)
		verdict = "freezes the screen";
	line("s", "name", a->name, "s", "path", a->path, "s", "version", a->version, "s", "verdict", verdict != NULL ? verdict : "runs", "i", "ms", drawn != 0 ? (int)((drawn - began) * 1000) : 0, "i", "window",
	    there != 0 ? (int)((there - began) * 1000) : 0, "i", "windows", f.windows, "i", "colors", f.colors, "i", "black", (int)(f.black * 100), "i", "x", (int)f.at.at.x, "i", "y", (int)f.at.at.y, "i", "w", (int)f.at.size.x,
	    "i", "h", (int)f.at.size.y, "b", "quits", quits, "s", "needs", verdict != NULL ? needs : "", "");
	if (verdict != NULL && !ended(p, how, sizeof(how)))
		say_sample(p);
	if (verdict != NULL)
		rest(6);
	if (!quits)
		stop(p);
	free(job);
}

/* Apps need the window server, which may still start. */
static void
wait_for_windows(void)
{
	double since = now();

	for (int i = 0; now() - since < 90; i++, rest(0.2)) {
		int status = 0;
		pid_t p = fork();
		if (p == 0) {
			int (*connection)(void) = (int (*)(void))call("_CGSDefaultConnection");
			alarm(20);
			_exit(connection != NULL && connection() != 0 ? 0 : 1);
		}
		while (waitpid(p, &status, 0) < 0 && errno == EINTR)
			;
		if (WIFEXITED(status) && WEXITSTATUS(status) == 0) {
			printf("UVM-APPS windows after %d looks\n", i + 1);
			return;
		}
	}
	printf("UVM-APPS no window server\n");
}

static void
say_log(void)
{
	char l[400];
	FILE *f = fopen("/private/var/tmp/uvm-app.txt", "r");

	for (int i = 0; f != NULL && i < 40 && fgets(l, sizeof(l), f) != NULL; i++)
		printf("UVM-LOG %s%s", l, strchr(l, '\n') != NULL ? "" : "\n");
	if (f != NULL)
		fclose(f);
	fflush(stdout);
}

int
main(int argc, char **argv)
{
	static struct app all[400];
	static const char *const usual[] = { "/System/Applications", "/Applications", "/System/Installation/CDIS", "/System/Library/CoreServices/Applications" };
	const char *what = argc > 1 ? argv[1] : "", *done = NULL, *only = NULL;
	int n = 0, i = 2;

	setlinebuf(stdout);
	for (; i < argc && argv[i][0] == '-'; i++) {
		if (strcmp(argv[i], "-open") == 0)
			by_open = true;
		else if (strcmp(argv[i], "-hold") == 0)
			hold = true;
		else if (strcmp(argv[i], "-jobs") == 0 && i + 1 < argc)
			jobs = argv[++i];
		else if (strcmp(argv[i], "-done") == 0 && i + 1 < argc)
			done = argv[++i];
		else if (strcmp(argv[i], "-only") == 0 && i + 1 < argc)
			only = argv[++i];
		else if (strcmp(argv[i], "-limit") == 0 && i + 1 < argc)
			limit = atoi(argv[++i]);
	}
	if (strcmp(what, "fault") == 0 && argc == 3) {
		struct app self = { .path = "uvm-apps" };
		char how[80] = "";
		pid_t p;

		if (strcmp(argv[2], "now") == 0)
			*(volatile int *)16 = 1;
		snprintf(self.program, sizeof(self.program), "%s", argv[0]);
		p = begin(&self, "now");
		while (!ended(p, how, sizeof(how)))
			rest(0.1);
		printf("UVM-CRASH check: %s\n", how);
		return (0);
	}
	if (strcmp(what, "list") != 0 && strcmp(what, "test") != 0) {
		fprintf(stderr, "usage: uvm-apps list [FOLDER...] | test [-open] [-hold] [-jobs FILE] [-done FILE] [-only FILE] [-limit SECONDS]\n");
		return (2);
	}
	if (i < argc)
		for (; i < argc; i++)
			n = apps_in(argv[i], 1, all, n, 400);
	else
		for (size_t u = 0; u < sizeof(usual) / sizeof(*usual); u++)
			n = apps_in(usual[u], 1, all, n, 400);
	if (what[0] == 'l') {
		for (i = 0; i < n; i++)
			line("s", "name", all[i].name, "s", "path", all[i].path, "s", "version", all[i].version, "s", "id", all[i].id, "s", "kind", risky(all[i].name) ? "left out" : all[i].hidden ? "hidden" : "app", "");
		printf("UVM-APPS listed %d\n", n);
		return (0);
	}
	wait_for_windows();
	for (i = 0; i < n; i++) {
		int status = 0;
		if (all[i].hidden || risky(all[i].name) || has_line(done, all[i].path) || (only != NULL && !has_line(only, all[i].path) && !has_line(only, all[i].name)))
			continue;
		printf("UVM-APPS begins %s\nUVM-APPS begins %s\n", all[i].path, all[i].path);
		pid_t p = fork();
		if (p == 0) {
			alarm((unsigned)limit + 90);
			one(&all[i]);
			_exit(0);
		}
		while (waitpid(p, &status, 0) < 0 && errno == EINTR)
			;
		if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
			if ((p = running(all[i].program)) != 0)
				kill(p, SIGKILL);
			line("s", "name", all[i].name, "s", "path", all[i].path, "s", "version", all[i].version, "s", "verdict", WIFSIGNALED(status) && WTERMSIG(status) == SIGALRM ? "the test took too long" : "the test itself ended", "");
		}
		say_log();
	}
	printf("UVM-APPS end\n");
	fflush(stdout);
	rest(0.2);
	printf("UVM-APPS end\n");
	return (0);
}
