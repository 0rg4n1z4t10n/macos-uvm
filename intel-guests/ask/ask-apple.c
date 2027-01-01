/*
 * ask-apple: asks Apple, as a Recovery on this Intel Mac does when it installs macOS, which installers and which Recovery it has for this Mac, and downloads the one that is chosen
 * into the folder in which this program lies. For the Terminal of a Recovery from 10.8 on, and for a Mac that starts normally.
 *
 * It reads three things of this Mac, the kind of its board, the board's serial number and the number in its ROM. They go into the request to osrecovery.apple.com and nowhere else: no line that this
 * program prints and no file that it writes has them.
 */
#include <fcntl.h>
#include <libgen.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifdef STAND_IN
#include "stand-in.h"
#else
#include <CommonCrypto/CommonDigest.h>
#include <sys/sysctl.h>
typedef const void *cf;
extern cf CFStringCreateWithCString(cf, const char *, uint32_t), IORegistryEntryCreateCFProperty(unsigned, cf, cf, uint32_t);
extern const uint8_t *CFDataGetBytePtr(cf);
extern long CFDataGetLength(cf);
extern unsigned long CFGetTypeID(cf), CFDataGetTypeID(void);
extern unsigned IORegistryEntryFromPath(unsigned, const char *);
#endif

/* libcurl, which every Recovery has, also where the command curl is missing. */
typedef void CURL;
extern CURL *curl_easy_init(void);
extern int curl_easy_setopt(CURL *, int, ...), curl_easy_perform(CURL *), curl_easy_getinfo(CURL *, int, ...);
extern const char *curl_easy_strerror(int);
extern void curl_easy_cleanup(CURL *);
extern void *curl_slist_append(void *, const char *);
enum { WRITEDATA = 10001, URL = 10002, POSTFIELDS = 10015, USERAGENT = 10018, COOKIE = 10022, HTTPHEADER = 10023, HEADERDATA = 10029, WRITEFUNCTION = 20011, PROGRESSFUNCTION = 20056, HEADERFUNCTION = 20079,
	RESUME_FROM_LARGE = 30116, SPEED_LIMIT = 19, SPEED_TIME = 20, NOPROGRESS = 43, NOBODY = 44, FAILONERROR = 45, POSTFIELDSIZE = 60, FILETIME = 69, CONNECTTIMEOUT = 78,
	INFO_CODE = 0x200002, INFO_FILETIME = 0x20000e, INFO_LENGTH = 0x30000f };

#define APPLE "4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14:"
static uint8_t rom[6];
static char board[80], serial[32], folder[PATH_MAX];
static const char *scheme = "https";

struct text { char s[16384]; size_t n; };
struct file { char address[600], token[2048]; double size; long date; };

static size_t
keep(char *p, size_t a, size_t b, void *to)
{
	struct text *t = to;
	size_t n = a * b, room = sizeof t->s - 1 - t->n;
	memcpy(t->s + t->n, p, n < room ? n : room);
	t->n += n < room ? n : room;
	t->s[t->n] = 0;
	return (a * b);
}

static size_t
property(const char *path, const char *name, void *to, size_t most)
{
	unsigned entry = IORegistryEntryFromPath(0, path);
	cf v = entry ? IORegistryEntryCreateCFProperty(entry, CFStringCreateWithCString(NULL, name, 0x08000100), NULL, 0) : NULL;
	if (!v || CFGetTypeID(v) != CFDataGetTypeID() || (size_t)CFDataGetLength(v) > most)
		return (0);
	memcpy(to, CFDataGetBytePtr(v), CFDataGetLength(v));
	return (CFDataGetLength(v));
}

static void
hex(char *to, const uint8_t *from, size_t n)
{
	for (size_t i = 0; i < n; i++)
		snprintf(to + 2 * i, 3, "%02X", from[i]);
}

static void
line(const char *text, const char *name, char *to, size_t size)
{
	const char *p = text;
	size_t n = strlen(name);
	*to = 0;
	while (p && strncmp(p, name, n))
		p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL;
	if (p && strcspn(p + n, "\r\n") < size)
		snprintf(to, size, "%.*s", (int)strcspn(p + n, "\r\n"), p + n);
}

static CURL *
call(const char *url, struct text *body, struct text *head)
{
	CURL *c = curl_easy_init();
	curl_easy_setopt(c, URL, url);
	curl_easy_setopt(c, USERAGENT, "InternetRecovery/1.0");
	curl_easy_setopt(c, CONNECTTIMEOUT, 20L);
	curl_easy_setopt(c, SPEED_LIMIT, 1L);
	curl_easy_setopt(c, SPEED_TIME, 60L);
	curl_easy_setopt(c, WRITEFUNCTION, keep);
	curl_easy_setopt(c, WRITEDATA, body);
	curl_easy_setopt(c, HEADERFUNCTION, keep);
	curl_easy_setopt(c, HEADERDATA, head);
	return (c);
}

/* One session and one request, as a Recovery makes them. MORE: the lines that only some Recoveries send. Says in WHY what came instead of a file. */
static bool
ask(const char *what, const char *more, struct file *f, char *why, size_t room)
{
	static struct text body, head;
	char url[200], session[1024], request[1024], cid[17], sum[65];
	uint8_t mixed[88], digest[32], both[sizeof serial + sizeof board];
	const char *server, *p;
	long code = 0;
	int r;

	memset(&body, 0, sizeof body), memset(&head, 0, sizeof head);
	snprintf(url, sizeof url, "%s://osrecovery.apple.com/", scheme);
	CURL *c = call(url, &body, &head);
	r = curl_easy_perform(c);
	curl_easy_cleanup(c);
	if (r) {
		snprintf(why, room, "no connection to Apple: %s", curl_easy_strerror(r));
		return (false);
	}
	p = strcasestr(head.s, "set-cookie: session=");
	snprintf(session, sizeof session, "%.*s", p ? (int)strcspn(p + 12, ";\r\n") : 0, p ? p + 12 : "");
	server = strrchr(session, '~');
	if (!server || strspn(server + 1, "0123456789abcdefABCDEF") != 64 || server[65]) {
		snprintf(why, room, "an answer that this program does not know");
		return (false);
	}
	arc4random_buf(mixed, 8);
	hex(cid, mixed, 8);
	for (int i = 0; i < 32; i++)
		sscanf(server + 1 + 2 * i, "%2hhx", &mixed[8 + i]);
	memcpy(mixed + 40, rom, 6);
	r = snprintf((char *)both, sizeof both, "%s%s", serial, board);
	CC_SHA256(both, r, mixed + 46);
	memset(mixed + 78, 0xcc, 10);
	CC_SHA256(mixed, sizeof mixed, digest);
	hex(sum, digest, 32);
	snprintf(request, sizeof request, "cid=%s\nsn=%s\nbid=%s\nk=%s%s", cid, serial, board, sum, more);

	memset(&body, 0, sizeof body), memset(&head, 0, sizeof head);
	snprintf(url, sizeof url, "%s://osrecovery.apple.com/InstallationPayload/%s", scheme, what);
	c = call(url, &body, &head);
	curl_easy_setopt(c, COOKIE, session);
	curl_easy_setopt(c, HTTPHEADER, curl_slist_append(NULL, "Content-Type: text/plain"));
	curl_easy_setopt(c, POSTFIELDS, request);
	curl_easy_setopt(c, POSTFIELDSIZE, (long)strlen(request));
	r = curl_easy_perform(c);
	curl_easy_getinfo(c, INFO_CODE, &code);
	curl_easy_cleanup(c);
	memset(request, 0, sizeof request), memset(mixed, 0, sizeof mixed), memset(both, 0, sizeof both);
	line(body.s, "AU: ", f->address, sizeof f->address);
	line(body.s, "AT: ", f->token, sizeof f->token);
	if (r || code != 200 || !*f->address || !*f->token) {
		snprintf(why, room, r ? "the connection broke" : "Apple says no (HTTP %ld)", code);
		return (false);
	}
	p = strstr(f->address, "://");
	size_t n = p ? strcspn(p + 3, "/:@?") : 0;
	if (strncmp(f->address, "http", 4) || n < 10 || strncmp(p + 3 + n - 10, ".apple.com", 10) || p[3 + n] != '/' ||
	    strspn(f->address, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:/._-") != strlen(f->address)) {
		snprintf(why, room, "an address that isn't Apple's");
		return (false);
	}
	if (strcasestr(f->address, serial)) {
		snprintf(why, room, "an address with this Mac's number in it, so it stays unsaid");
		return (false);
	}
	return (true);
}

static CURL *
get(const struct file *f, struct text *body, struct text *head)
{
	char cookie[2100];
	CURL *c = call(f->address, body, head);
	snprintf(cookie, sizeof cookie, "AssetToken=%s", f->token);
	curl_easy_setopt(c, COOKIE, cookie);
	curl_easy_setopt(c, FAILONERROR, 1L);
	return (c);
}

static bool
look(struct file *f)
{
	static struct text body, head;
	CURL *c = get(f, &body, &head);
	curl_easy_setopt(c, NOBODY, 1L);
	curl_easy_setopt(c, FILETIME, 1L);
	int r = curl_easy_perform(c);
	f->size = -1, f->date = -1;
	curl_easy_getinfo(c, INFO_LENGTH, &f->size);
	curl_easy_getinfo(c, INFO_FILETIME, &f->date);
	curl_easy_cleanup(c);
	return (!r && f->size > 0);
}

static off_t there;
static int
shown(void *to, double total, double now, double a, double b)
{
	static time_t last;
	(void)to, (void)a, (void)b;
	if (total > 0 && time(NULL) != last) {
		last = time(NULL);
		printf("\r%.2f of %.2f GB ", (there + now) / 1e9, (there + total) / 1e9);
		fflush(stdout);
	}
	return (0);
}

static int
fetch(const struct file *f)
{
	static struct text head;
	static uint8_t piece[1 << 20];
	char path[PATH_MAX + 700], sum[65];
	const char *name = strrchr(f->address, '/'), *dir = name;
	uint8_t digest[32];
	CC_SHA256_CTX sha;
	struct stat st;
	size_t n;
	int r = 0;

	while (dir > f->address && dir[-1] != '/')
		dir--;
	snprintf(path, sizeof path, "%s/%.*s-%s", folder, (int)(name - dir), dir, name + 1);
	FILE *to = fopen(path, "ab");
	if (!to) {
		printf("This folder can't be written: %s\n", folder);
		return (1);
	}
	for (int try = 0; try < 20; try++) {
		fflush(to);
		there = fstat(fileno(to), &st) ? 0 : st.st_size;
		if (there >= (off_t)f->size || ferror(to))
			break;
		if (try)
			sleep(3);
		CURL *c = get(f, NULL, &head);
		curl_easy_setopt(c, WRITEFUNCTION, fwrite);
		curl_easy_setopt(c, WRITEDATA, to);
		curl_easy_setopt(c, RESUME_FROM_LARGE, there);
		curl_easy_setopt(c, PROGRESSFUNCTION, shown);
		curl_easy_setopt(c, NOPROGRESS, 0L);
		r = curl_easy_perform(c);
		curl_easy_cleanup(c);
	}
	fclose(to);
	if (stat(path, &st) || st.st_size != (off_t)f->size) {
		printf("\nIt did not come to its end: %s. Start this again to go on with it. A stick with the old MS-DOS format takes no file over 4 GB.\n", r ? curl_easy_strerror(r) : "the stick took no more");
		return (1);
	}
	printf("\nAll there. Reading it once more for its sum.\n");
	CC_SHA256_Init(&sha);
	if (!(to = fopen(path, "rb")))
		return (1);
	while ((n = fread(piece, 1, sizeof piece, to)) > 0)
		CC_SHA256_Update(&sha, piece, n);
	fclose(to);
	CC_SHA256_Final(digest, &sha);
	hex(sum, digest, 32);
	printf("%s\nSHA-256 %s\n", path, sum);
	sync();
	return (0);
}

int
main(int argc, char **argv)
{
	static const struct { const char *said, *what, *more; } way[] = {
		{ "installer, asked as 10.9's Recovery does", "OSInstaller", "" },
		{ "the Recovery that came with this Mac", "RecoveryImage", "\nfg=%s\nos=default" },
		{ "installer, asked as 10.9 (13A603)", "OSInstaller", "\npv=10.9\npbv=13A603" },
		{ "installer, asked as 10.9.5 (13F34)", "OSInstaller", "\npv=10.9.5\npbv=13F34" },
		{ "installer, asked as 10.10 (14A389)", "OSInstaller", "\npv=10.10\npbv=14A389" },
		{ "installer, asked as 10.11 (15A284)", "OSInstaller", "\npv=10.11\npbv=15A284" },
		{ "installer, asked as 10.12 (16A323)", "OSInstaller", "\npv=10.12\npbv=16A323" },
		{ "installer, asked as 10.13 (17A365)", "OSInstaller", "\npv=10.13\npbv=17A365" },
		{ "installer, asked as 10.14 (18A391)", "OSInstaller", "\npv=10.14\npbv=18A391" },
		{ "installer, asked as 10.15 (19A583)", "OSInstaller", "\npv=10.15\npbv=19A583" },
	};
	static struct file files[sizeof way / sizeof *way];
	char why[300], more[200], answer[32], other[65], own[PATH_MAX];
	uint8_t random[32];
	struct statfs fs;
	size_t n = 0, k;
	int arm = 0;

	(void)argc;
	k = sizeof arm;
	if (!sysctlbyname("hw.optional.arm64", &arm, &k, NULL, 0) && arm) {
		printf("This is a Mac with Apple silicon. This program is for one with an Intel processor.\n");
		return (1);
	}
	snprintf(own, sizeof own, "%s", argv[0]);
	if (!realpath(dirname(own), folder) || statfs(folder, &fs) || fs.f_flags & MNT_ROOTFS) {
		printf("Please start this from a USB stick, by its whole path, such as /Volumes/STICK/ask-apple.\n");
		return (1);
	}
	printf("This asks Apple which macOS installers and which Recovery it has for this Mac. For that it sends the kind of this Mac's board, the board's serial number and the number in its ROM\n"
	    "to osrecovery.apple.com, ten times, as the Mac's own Recovery does. It doesn't show or save them, uses no Apple Account and changes nothing on the Mac.\n"
	    "Afterwards you can choose one file, 0.5 to 8 GB. It goes to %s, which has %.1f GB free.\n\nGo on? [y/N] ", folder, (double)fs.f_bavail * fs.f_bsize / 1e9);
	if (!fgets(answer, sizeof answer, stdin) || (*answer | 32) != 'y')
		return (0);

	k = property("IODeviceTree:/options", APPLE "MLB", serial, sizeof serial - 1);
	while (k && (serial[k - 1] == 0 || serial[k - 1] == ' '))
		serial[--k] = 0;
	if (property("IODeviceTree:/options", APPLE "ROM", rom, sizeof rom) != sizeof rom || k < 13 || strspn(serial, "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ") != k ||
	    !property("IODeviceTree:/", "board-id", board, sizeof board - 1) || strncmp(board, "Mac-", 4)) {
		printf("This Mac doesn't show what Apple asks for.\n");
		return (1);
	}
	printf("\n");
	for (size_t i = 0; i < sizeof way / sizeof *way; i++) {
		arc4random_buf(random, sizeof random);
		hex(other, random, sizeof random);
		snprintf(more, sizeof more, i == 1 ? way[i].more : "%s", i == 1 ? other : way[i].more);
		if (!ask(way[i].what, more, &files[n], why, sizeof why)) {
			if (!i && !strncmp(why, "no connection", 13) && !strcmp(scheme, "https")) {
				printf("%s.\nThis old system may not know the encryption that Apple's server wants. Ask without encryption? Others in the same network could then read the numbers. [y/N] ", why);
				if (!fgets(answer, sizeof answer, stdin) || (*answer | 32) != 'y')
					return (1);
				scheme = "http", i--;
				continue;
			}
			printf("   %s: %s\n", way[i].said, why);
			continue;
		}
		for (k = 0; k < n && strcmp(files[k].address, files[n].address); k++)
			;
		if (k < n) {
			printf("   %s: the same as %zu\n", way[i].said, k + 1);
			continue;
		}
		if (!look(&files[n])) {
			printf("   %s: Apple names a file but doesn't give it\n", way[i].said);
			continue;
		}
		char date[40] = "unknown";
		if (files[n].date > 0)
			strftime(date, sizeof date, "%Y-%m-%d", gmtime(&files[n].date));
		n++;
		printf("%2zu %s: %.2f GB of %s\n   %s\n", n, way[i].said, files[n - 1].size / 1e9, date, files[n - 1].address);
	}
	memset(rom, 0, sizeof rom), memset(serial, 0, sizeof serial), memset(board, 0, sizeof board);
	if (!n)
		return (1);
	printf("\nWhich one shall be downloaded? A number, or Return for none: ");
	if (!fgets(answer, sizeof answer, stdin) || !(k = strtoul(answer, NULL, 10)) || k > n)
		return (0);
	return (fetch(&files[k - 1]));
}
