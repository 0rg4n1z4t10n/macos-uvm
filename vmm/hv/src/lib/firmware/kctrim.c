/*
 * Shortens the property list of a kernel collection (__PRELINK_INFO,__info)
 * in guest memory, before the kernel parses it.
 *
 * The caller says what may go; entries that something kept still needs stay,
 * whatever it says. IDs nobody refers to always go: the kernel looks through
 * all earlier ones for each (OSUnserializeXML.y rememberObject). An object
 * whose text goes while a later IDREF still wants it moves to that place.
 *
 * Returns the length of the text now in the buffer, without its NUL. On any
 * doubt (no NUL, text the kernel would refuse, a form not handled here, no
 * memory) the buffer stays as it was.
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xhyve/firmware/kctrim.h>

#define MAX_DEPTH 64
#define MAX_MOVES 32
#define MAX_ID (1u << 22)
#define MAX_KEXTS 4096
#define NAME_MAX_LEN 30

enum kind { KEY, STRING, DATA, INTEGER, BOOLEAN, DICT, ARRAY, SET, REF };

static const struct {
	const char *name;
	enum kind kind;
} elements[] = {
	{"key", KEY}, {"string", STRING}, {"data", DATA}, {"integer", INTEGER}, {"true", BOOLEAN},
	{"false", BOOLEAN}, {"dict", DICT}, {"array", ARRAY}, {"set", SET},
};

struct node {
	uint32_t start, body, body_end, end;	/* offsets: "<", first and last byte inside, after ">" */
	uint32_t next;				/* the first node after this one's children */
	uint32_t id;				/* ID or IDREF plus one, 0 for none */
	uint32_t id_at;				/* where the ID attribute starts */
	uint32_t bundle;			/* of a list entry: its identifier's node */
	uint8_t id_len, kind, drop;
};

struct id {
	uint32_t def, refs;
	uint8_t done;
};

struct trim {
	const char *text;
	uint32_t len;
	struct node *n;
	uint32_t count, cap;
	struct id *ids;
	uint32_t max_id;
	char *out;
	uint32_t out_len;
	int moves, final, bad;
	kc_trim_fn may_go;
	void *ctx;
};

struct tag {
	uint32_t name, name_len, end, id, id_at, id_len;
	uint8_t close, empty, ref;
};

static int
is_name(char c)
{
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-';
}

static int
equal(const char *text, uint32_t len, const char *s)
{
	return len == strlen(s) && memcmp(text, s, len) == 0;
}

/* The tag at p, by the rules of getTag() in OSUnserializeXML.y. */
static int
read_tag(const char *t, uint32_t p, struct tag *tag)
{
	memset(tag, 0, sizeof(*tag));
	p++;
	if (t[p] == '/') {
		tag->close = 1;
		p++;
	}
	tag->name = p;
	while (is_name(t[p]))
		p++;
	tag->name_len = p - tag->name;
	if (tag->name_len == 0 || tag->name_len > NAME_MAX_LEN || t[tag->name] == '-' || (t[tag->name] >= '0' && t[tag->name] <= '9'))
		return 0;
	while (t[p] == ' ' || t[p] == '\t') {
		uint32_t at = p, name, value, len;
		while (t[p] == ' ' || t[p] == '\t')
			p++;
		name = p;
		while (is_name(t[p]))
			p++;
		len = p - name;
		if (len == 0 || len > NAME_MAX_LEN || t[p] != '=' || t[p + 1] != '"')
			return 0;
		value = p += 2;
		while (t[p] != '"' && t[p] != 0)
			p++;
		if (t[p] == 0 || p - value > NAME_MAX_LEN)
			return 0;
		if (len >= 2 && t[name] == 'I' && t[name + 1] == 'D') {
			tag->ref = len == 5;
			if (tag->id != 0 || (len != 2 && !equal(t + name, len, "IDREF")))
				return 0;
			if (p == value || p - value > 7 || (t[value] == '0' && p - value > 1) || p - at > 100)
				return 0;
			for (uint32_t i = value; i < p; i++) {
				if (t[i] < '0' || t[i] > '9')
					return 0;
				tag->id = tag->id * 10 + (uint32_t)(t[i] - '0');
			}
			if (++tag->id > MAX_ID)
				return 0;
			tag->id_at = at;
			tag->id_len = p + 1 - at;
		}
		p++;
	}
	if (t[p] == '/') {
		tag->empty = 1;
		p++;
	}
	if (t[p] != '>' || (tag->close && (tag->empty || t[p - 1] == '"')))
		return 0;
	tag->end = p + 1;
	return 1;
}

/* Skips white space, comments, <?...?>, <!...> and plist tags. */
static int
skip(const char *t, uint32_t *at, int prolog)
{
	uint32_t p = *at;

	for (;;) {
		struct tag tag;
		while (t[p] == ' ' || t[p] == '\t' || t[p] == '\n')
			p++;
		if (t[p] == '<' && (t[p + 1] == '!' || t[p + 1] == '?')) {
			const char *e;
			if (strncmp(t + p, "<!--", 4) == 0) {
				if ((e = strstr(t + p + 4, "--")) == NULL || e[2] != '>')
					return 0;
				e += 3;
			} else if (!prolog || (e = strchr(t + p, '>')) == NULL || (t[p + 1] == '?' && e[-1] != '?') ||
			    !((t[p + 2] >= 'a' && t[p + 2] <= 'z') || (t[p + 2] >= 'A' && t[p + 2] <= 'Z')) ||
			    memchr(t + p, '[', (size_t)(e - t) - p) != NULL) {
				return 0;
			} else {
				e++;
			}
			p = (uint32_t)(e - t);
		} else if (prolog && t[p] == '<' && read_tag(t, p, &tag) && equal(t + tag.name, tag.name_len, "plist") && !tag.empty) {
			p = tag.end;
		} else {
			*at = p;
			return 1;
		}
	}
}

static int
text_ok(const char *t, uint32_t from, uint32_t to, enum kind kind)
{
	if (kind == INTEGER) {
		int hex = to - from > 1 && t[from] == '0' && t[from + 1] == 'x';
		if (hex)
			from += 2;
		else if (from < to && t[from] == '-')
			from++;
		for (; from < to; from++)
			if (!((t[from] >= '0' && t[from] <= '9') || (hex && t[from] >= 'a' && t[from] <= 'f')))
				return 0;
	} else if (kind != DATA) {
		for (; from < to; from++)
			if (t[from] == '&' && strncmp(t + from, "&lt;", 4) != 0 && strncmp(t + from, "&gt;", 4) != 0 &&
			    strncmp(t + from, "&amp;", 5) != 0)
				return 0;
	}
	return 1;
}

/* Fills the nodes, in the order of the text. */
static int
parse(struct trim *s)
{
	const char *t = s->text;
	uint32_t open[MAX_DEPTH], items[MAX_DEPTH], p = 0;
	int depth = 0;

	s->count = 0;
	s->max_id = 0;
	do {
		struct tag tag;
		struct node *n;
		size_t e = 0;

		if (!skip(t, &p, s->count == 0) || t[p] != '<' || !read_tag(t, p, &tag))
			return 0;
		if (tag.close) {
			if (depth == 0)
				return 0;
			n = &s->n[open[--depth]];
			if (!equal(t + tag.name, tag.name_len, n->kind == DICT ? "dict" : n->kind == ARRAY ? "array" : "set") ||
			    (n->kind == DICT && items[depth] % 2 != 0))
				return 0;
			n->body_end = p;
			n->end = p = tag.end;
			n->next = s->count;
			continue;
		}
		if (s->count == s->cap)
			return 0;
		n = &s->n[s->count];
		memset(n, 0, sizeof(*n));
		if (tag.ref) {
			if (!tag.empty)
				return 0;
			n->kind = REF;
		} else {
			while (e < sizeof(elements) / sizeof(elements[0]) && !equal(t + tag.name, tag.name_len, elements[e].name))
				e++;
			if (e == sizeof(elements) / sizeof(elements[0]))
				return 0;
			n->kind = (uint8_t)elements[e].kind;
		}
		if (depth > 0 ? (n->kind == KEY) != (s->n[open[depth - 1]].kind == DICT && items[depth - 1] % 2 == 0) : n->kind != DICT)
			return 0;
		if (depth > 0)
			items[depth - 1]++;
		n->start = p;
		n->id = tag.id;
		n->id_at = tag.id_at;
		n->id_len = (uint8_t)tag.id_len;
		n->body = n->body_end = n->end = tag.end;
		if (tag.id > s->max_id)
			s->max_id = tag.id;
		s->count++;
		n->next = s->count;
		p = tag.end;
		if (tag.empty) {
			if (n->kind == KEY)
				return 0;
		} else if (n->kind == BOOLEAN) {
			return 0;
		} else if (n->kind >= DICT) {
			if (depth == MAX_DEPTH)
				return 0;
			items[depth] = 0;
			open[depth++] = s->count - 1;
		} else {
			while (t[p] != '<' && t[p] != 0)
				p++;
			n->body_end = p;
			if (t[p] == 0 || !text_ok(t, n->body, p, n->kind) || !read_tag(t, p, &tag) || !tag.close ||
			    !equal(t + tag.name, tag.name_len, elements[e].name))
				return 0;
			n->end = p = tag.end;
		}
	} while (depth > 0);
	return skip(t, &p, 1) && t[p] == 0;
}

/* Every IDREF must name one object that ended before it. */
static int
link_ids(struct trim *s)
{
	memset(s->ids, 0, (s->max_id + 1) * sizeof(*s->ids));
	for (uint32_t i = 0; i < s->count; i++) {
		struct node *n = &s->n[i];
		if (n->id == 0 || n->kind == REF || i == 0)
			continue;
		if (s->ids[n->id].def != 0)
			return 0;
		s->ids[n->id].def = i;
	}
	for (uint32_t i = 0; i < s->count; i++) {
		struct node *n = &s->n[i];
		if (n->kind != REF)
			continue;
		const struct node *d = &s->n[s->ids[n->id].def];
		if (s->ids[n->id].def == 0 || d->end > n->start || d->kind == KEY || d->kind == BOOLEAN)
			return 0;
		s->ids[n->id].refs++;
	}
	return 1;
}

static int
by_value(const void *a, const void *b)
{
	uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;

	return x < y ? -1 : x > y;
}

/* The kernel refuses the whole list when a dictionary has a key twice. Apple's has one with thousands of keys, so this compares hashes. */
static int
keys_differ(const struct trim *s)
{
	uint64_t *hashes = malloc((s->count + 1) * sizeof(*hashes));

	if (hashes == NULL)
		return 0;
	for (uint32_t i = 0; i < s->count; i++) {
		uint32_t keys = 0;
		if (s->n[i].kind != DICT)
			continue;
		for (uint32_t k = i + 1; k < s->n[i].next; k = s->n[k + 1].next) {
			uint64_t hash = 0xcbf29ce484222325ull;
			for (uint32_t p = s->n[k].body; p < s->n[k].body_end; p++)
				hash = (hash ^ (uint8_t)s->text[p]) * 0x100000001b3ull;
			hashes[keys++] = hash;
		}
		qsort(hashes, keys, sizeof(*hashes), by_value);
		for (uint32_t k = 1; k < keys; k++)
			if (hashes[k] == hashes[k - 1]) {
				free(hashes);
				return 0;
			}
	}
	free(hashes);
	return 1;
}

static uint32_t
resolve(const struct trim *s, uint32_t i)
{
	return s->n[i].kind == REF ? s->ids[s->n[i].id].def : i;
}

/* Only reached from one place, so it can change without changing another. */
static int
unshared(const struct trim *s, uint32_t i)
{
	return s->n[i].kind != REF && (s->n[i].id == 0 || s->ids[s->n[i].id].refs == 0);
}

static const char *
body(const struct trim *s, uint32_t i, uint32_t *len)
{
	*len = s->n[i].body_end - s->n[i].body;
	return s->text + s->n[i].body;
}

/* The value of a key, 0 if it is not there. */
static uint32_t
find(const struct trim *s, uint32_t dict, const char *key)
{
	uint32_t len;

	for (uint32_t k = dict + 1; k < s->n[dict].next; k = s->n[k + 1].next) {
		const char *name = body(s, k, &len);
		if (equal(name, len, key))
			return k + 1;
	}
	return 0;
}

/* A string without entities, 0 if there is none. */
static uint32_t
find_string(struct trim *s, uint32_t dict, const char *key)
{
	uint32_t v = find(s, dict, key), len;

	if (v == 0 || s->n[v = resolve(s, v)].kind != STRING)
		return 0;
	const char *text = body(s, v, &len);
	if (memchr(text, '&', len) != NULL)
		s->bad = 1;
	return v;
}

static int
is_true(const struct trim *s, uint32_t dict, const char *key)
{
	uint32_t v = find(s, dict, key);

	return v != 0 && s->text[s->n[v].start + 1] == 't';
}

static int
ask(struct trim *s, enum kc_trim_what what, uint32_t bundle, uint32_t name)
{
	uint32_t bundle_len, len = 0;
	const char *b = body(s, bundle, &bundle_len), *t = name != 0 ? body(s, name, &len) : NULL;

	return s->may_go != NULL && s->may_go(s->ctx, what, b, bundle_len, t, len) != 0;
}

/* Loaded by name (bootstrap.cpp sKernelComponentNames, loadKernelExternalComponents, loadSecurityExtensions) or a list of its own. */
static int
required(const struct trim *s, uint32_t kext, uint32_t bundle)
{
	static const char *const prefixes[] = {"com.apple.kernel", "com.apple.kpi.", "com.apple.kec."};
	static const char *const names[] = {"com.apple.iokit.IONVRAMFamily", "com.apple.driver.AppleNMI",
	    "com.apple.iokit.IOSystemManagementFamily", "com.apple.iokit.ApplePlatformFamily", "com.apple.driver.KextExcludeList"};
	uint32_t len;
	const char *id = body(s, bundle, &len);

	for (size_t i = 0; i < sizeof(prefixes) / sizeof(prefixes[0]); i++)
		if (len >= strlen(prefixes[i]) && memcmp(id, prefixes[i], strlen(prefixes[i])) == 0)
			return 1;
	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++)
		if (equal(id, len, names[i]))
			return 1;
	return is_true(s, kext, "OSKernelResource") || is_true(s, kext, "OSKernelResource_x86_64") || is_true(s, kext, "AppleKernelExternalComponent");
}

static int
kernel_reads(const char *key, uint32_t len)
{
	static const char *const prefixes[] = {"OS", "IO", "_", "Apple", "kOS", "ModuleIndex", "CFBundleIdentifier",
	    "CFBundleVersion", "CFBundleExecutable", "CFBundlePackageType", "CFBundleUEXTExecutable", "CFBundleDriverKitUUID"};

	/* The exclude list's second half, 0.8 of the 4.3 MB of Apple's list: only user space reads it, from the bundle. */
	if (equal(key, len, "OSKextSigExceptionHashList"))
		return 0;
	for (size_t i = 0; i < sizeof(prefixes) / sizeof(prefixes[0]); i++)
		if (len >= strlen(prefixes[i]) && memcmp(key, prefixes[i], strlen(prefixes[i])) == 0)
			return 1;
	return 0;
}

static const char *const personality_keys[] = {"IOKitPersonalities", "IOKitPersonalities_x86_64"};
static const char *const library_keys[] = {"OSBundleLibraries", "OSBundleLibraries_x86_64"};

/* A dictionary under either name of a key, 0 if there is none. */
static uint32_t
find_dict(const struct trim *s, uint32_t dict, const char *key)
{
	uint32_t v = find(s, dict, key);

	return v != 0 && s->n[resolve(s, v)].kind == DICT ? v : 0;
}

/* A driver with this key starts only when BSD's start has come as far as bsd_autoconf. */
static void
choose_wait(struct trim *s, uint32_t personality, uint32_t bundle)
{
	uint32_t v = find(s, personality, "IOResourceMatch"), match = find_string(s, personality, "IOResourceMatch"), len;

	if (match == 0)
		return;
	const char *name = body(s, match, &len);
	if (equal(name, len, "IOBSD") && ask(s, KC_TRIM_WAIT, bundle, find_string(s, personality, "IOClass")))
		s->n[v].drop = 1;
}

static void
choose_personalities(struct trim *s, uint32_t kext, uint32_t bundle, int all)
{
	for (int a = 0; a < 2; a++) {
		uint32_t v = find_dict(s, kext, personality_keys[a]), left = 0;
		if (v == 0)
			continue;
		if (!all && unshared(s, v)) {
			for (uint32_t k = v + 1; k < s->n[v].next; k = s->n[k + 1].next) {
				uint32_t p = resolve(s, k + 1);
				if (s->n[p].kind != DICT)
					s->bad = 1;
				else if (ask(s, KC_TRIM_PERSONALITY, bundle, find_string(s, p, "IOProviderClass")))
					s->n[k + 1].drop = 1;
				else if (unshared(s, k + 1))
					choose_wait(s, k + 1, bundle);
				left += !s->n[k + 1].drop;
			}
		}
		if (all || (unshared(s, v) && left == 0))
			s->n[v].drop = 1;
	}
}

/* Takes back what a kept entry needs; true if that brought one back. */
static int
restore(struct trim *s, uint32_t list, uint32_t name)
{
	uint32_t len, id_len;
	const char *want = body(s, name, &len);
	int found = 0;

	if (memchr(want, '&', len) != NULL)
		s->bad = 1;
	for (uint32_t c = list + 1; c < s->n[list].next; c = s->n[c].next) {
		const char *id = body(s, s->n[c].bundle, &id_len);
		if (s->n[c].drop && id_len == len && memcmp(id, want, len) == 0) {
			s->n[c].drop = 0;
			found = 1;
		}
	}
	return found;
}

static int
restore_needed(struct trim *s, uint32_t list, uint32_t kext)
{
	static const char *const modules[] = {"CFBundleIdentifier", "CFBundleIdentifierKernel"};
	int found = 0;

	for (int a = 0; a < 2; a++) {
		uint32_t v = find_dict(s, kext, library_keys[a]);
		if (v != 0)
			for (uint32_t d = resolve(s, v), k = d + 1; k < s->n[d].next; k = s->n[k + 1].next)
				found |= restore(s, list, k);
		v = find_dict(s, kext, personality_keys[a]);
		if (v == 0 || s->n[v].drop)
			continue;
		for (uint32_t d = resolve(s, v), k = d + 1; k < s->n[d].next; k = s->n[k + 1].next) {
			uint32_t p = resolve(s, k + 1), m;
			if (s->n[k + 1].drop || s->n[p].kind != DICT)
				continue;
			for (int i = 0; i < 2; i++)
				if ((m = find_string(s, p, modules[i])) != 0)
					found |= restore(s, list, m);
		}
	}
	return found;
}

static int
choose(struct trim *s)
{
	uint32_t list = find(s, 0, "_PrelinkInfoDictionary"), kexts = 0;
	int again = 1;

	if (list == 0 || s->n[list].kind != ARRAY || !unshared(s, list))
		return 0;
	for (uint32_t c = list + 1; c < s->n[list].next; c = s->n[c].next) {
		uint32_t k = resolve(s, c), len;
		if (++kexts > MAX_KEXTS || s->n[k].kind != DICT || (s->n[c].bundle = find_string(s, k, "CFBundleIdentifier")) == 0)
			return 0;
		const char *id = body(s, s->n[c].bundle, &len);
		if (len == 0)
			return 0;
		for (uint32_t b = list + 1; b < c; b = s->n[b].next) {
			uint32_t other_len;
			const char *other = body(s, s->n[b].bundle, &other_len);
			if (other_len == len && memcmp(other, id, len) == 0)
				return 0;
		}
		int library = find(s, k, personality_keys[0]) == 0 && find(s, k, personality_keys[1]) == 0;
		if (!required(s, k, s->n[c].bundle))
			s->n[c].drop = (uint8_t)ask(s, is_true(s, k, "AppleSecurityExtension") ? KC_TRIM_SECURITY : library ? KC_TRIM_LIBRARY : KC_TRIM_KEXT, s->n[c].bundle, 0);
		if (unshared(s, c))
			choose_personalities(s, c, s->n[c].bundle, s->n[c].drop);
	}
	while (again && !s->bad) {
		again = 0;
		for (uint32_t c = list + 1; c < s->n[list].next; c = s->n[c].next)
			if (!s->n[c].drop)
				again |= restore_needed(s, list, resolve(s, c));
	}
	for (uint32_t c = list + 1; c < s->n[list].next; c = s->n[c].next) {
		if (s->n[c].drop && !s->bad)
			ask(s, KC_TRIM_GONE, s->n[c].bundle, 0);
		if (s->n[c].drop || !unshared(s, c))
			continue;
		for (uint32_t k = c + 1; k < s->n[c].next; k = s->n[k + 1].next) {
			uint32_t len;
			const char *key = body(s, k, &len);
			if (!kernel_reads(key, len) && ask(s, KC_TRIM_KEY, s->n[c].bundle, k))
				s->n[k + 1].drop = 1;
		}
	}
	return !s->bad;
}

static void
put(struct trim *s, const char *from, uint32_t len)
{
	if (!s->final || s->bad)
		return;
	if (len > s->len - s->out_len) {
		s->bad = 1;
		return;
	}
	memcpy(s->out + s->out_len, from, len);
	s->out_len += len;
}

static void
put_span(struct trim *s, uint32_t from, uint32_t to)
{
	put(s, s->text + from, to - from);
}

/* Writes a node: twice for all, first to count the IDREFs that are left. */
static void
emit(struct trim *s, uint32_t i, int whole)
{
	const struct node *n = &s->n[i];
	struct id *id = n->id != 0 && n->kind != BOOLEAN ? &s->ids[n->id] : NULL;

	if (s->bad)
		return;
	if (n->kind == REF && !id->done) {
		if (++s->moves > MAX_MOVES)
			s->bad = 1;
		else
			emit(s, id->def, 1);
		s->moves--;
		return;
	}
	if (id != NULL && id->done) {
		if (n->kind == REF) {
			put_span(s, n->start, n->end);
		} else {
			char ref[32];
			put(s, ref, (uint32_t)snprintf(ref, sizeof(ref), "<reference IDREF=\"%u\"/>", n->id - 1));
		}
		if (!s->final)
			id->refs++;
		return;
	}
	if (n->id != 0 && (id == NULL || (s->final && id->refs == 0))) {
		put_span(s, n->start, n->id_at);
		put_span(s, n->id_at + n->id_len, n->body);
	} else {
		put_span(s, n->start, n->body);
	}
	if (n->kind == DICT) {
		for (uint32_t k = i + 1; k < n->next; k = s->n[k + 1].next) {
			if (s->n[k + 1].drop && !whole)
				continue;
			emit(s, k, whole);
			emit(s, k + 1, whole);
		}
	} else if (n->kind > DICT) {
		for (uint32_t c = i + 1; c < n->next; c = s->n[c].next)
			if (!s->n[c].drop || whole)
				emit(s, c, whole);
	} else {
		put_span(s, n->body, n->body_end);
	}
	put_span(s, n->body_end, n->end);
	if (id != NULL)
		id->done = 1;
}

static int
write_out(struct trim *s, int final)
{
	s->final = final;
	s->out_len = 0;
	s->moves = 0;
	for (uint32_t i = 0; i <= s->max_id; i++) {
		s->ids[i].done = 0;
		if (!final)
			s->ids[i].refs = 0;
	}
	put_span(s, 0, s->n[0].start);
	emit(s, 0, 0);
	put_span(s, s->n[0].end, s->len);
	return !s->bad;
}

size_t
kc_trim_prelink_info(char *xml, size_t len, kc_trim_fn may_go, void *ctx)
{
	struct trim s = {.text = xml, .may_go = may_go, .ctx = ctx};
	const char *nul = memchr(xml, 0, len);
	size_t result = nul != NULL ? (size_t)(nul - xml) : len;

	if (nul == NULL || result > UINT32_MAX / 2)
		return result;
	s.len = (uint32_t)result;
	for (uint32_t i = 0; i < s.len; i++)
		s.cap += xml[i] == '<';
	if (s.cap == 0 || (s.n = malloc(s.cap * sizeof(*s.n))) == NULL)
		return result;
	if (parse(&s) && (s.ids = malloc((s.max_id + 1) * sizeof(*s.ids) + s.len + 1)) != NULL && link_ids(&s)) {
		s.out = (char *)&s.ids[s.max_id + 1];
		if (keys_differ(&s) && choose(&s) && write_out(&s, 0) && write_out(&s, 1)) {
			s.out[s.out_len] = 0;
			s.text = s.out;
			if (parse(&s) && link_ids(&s)) {
				memcpy(xml, s.out, s.out_len);
				memset(xml + s.out_len, 0, result - s.out_len);
				result = s.out_len;
			}
		}
	}
	free(s.ids);
	free(s.n);
	return result;
}
