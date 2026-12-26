/* trim LIST [CLASS|DRIVER,...] [KEXTS-FILE]: shortens a list of drivers (kctrim.c) as the loader would, writes it to LIST.short and says what is left. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <xhyve/firmware/kctrim.h>

static const char *classes = "", *kexts;
static int gone;

static int
listed(const char *list, char end, const char *name, size_t len)
{
	for (const char *c = list; *c; ) {
		size_t n = strcspn(c, end == ',' ? "," : "\n");
		if ((n == len && memcmp(c, name, len) == 0) || (n > 0 && c[n - 1] == '*' && n - 1 <= len && memcmp(c, name, n - 1) == 0))
			return 1;
		c += n + (c[n] != 0);
	}
	return 0;
}

static int
may_go(void *ctx, enum kc_trim_what what, const char *bundle, size_t bundle_len, const char *name, size_t name_len)
{
	(void)ctx;
	if (what == KC_TRIM_GONE)
		gone++;
	if (what == KC_TRIM_KEXT || what == KC_TRIM_LIBRARY)
		return kexts != NULL && !listed(kexts, '\n', bundle, bundle_len);
	if (what == KC_TRIM_PERSONALITY)
		return listed(classes, ',', bundle, bundle_len) || (name != NULL && listed(classes, ',', name, name_len));
	return what == KC_TRIM_KEY;
}

static char *
slurp(const char *path, size_t *len)
{
	FILE *f = fopen(path, "rb");
	char *text = NULL;
	size_t room = 0, n = 0, got;

	if (f == NULL)
		exit((perror(path), 1));
	do {
		text = realloc(text, room += 1 << 20);
		n += got = fread(text + n, 1, room - n - 1, f);
	} while (got != 0);
	fclose(f);
	text[n] = 0;
	*len = n;
	return text;
}

static size_t
tags(const char *text)
{
	size_t n = 0;

	for (; (text = strchr(text, '<')) != NULL; text++)
		n += text[1] != '/';
	return n;
}

int
main(int argc, char **argv)
{
	struct timespec a, b;
	size_t was, len;
	char *list = slurp(argv[1], &was), out[4096];

	if (argc > 2)
		classes = argv[2];
	if (argc > 3)
		kexts = slurp(argv[3], &len);
	size_t tags_before = tags(list);
	clock_gettime(CLOCK_MONOTONIC, &a);
	size_t now = kc_trim_prelink_info(list, was + 1, may_go, NULL);
	clock_gettime(CLOCK_MONOTONIC, &b);
	printf("list of drivers: %zu bytes and %zu tags, was %zu and %zu; %d entries left out, %.0f ms\n", now, tags(list), was, tags_before, gone,
	    (double)(b.tv_sec - a.tv_sec) * 1e3 + (double)(b.tv_nsec - a.tv_nsec) / 1e6);
	snprintf(out, sizeof(out), "%s.short", argv[1]);
	FILE *f = fopen(out, "wb");
	return f == NULL || fwrite(list, 1, now, f) != now || fclose(f) != 0;
}
