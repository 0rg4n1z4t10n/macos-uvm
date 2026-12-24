#include "json.h"

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_DEPTH 32
#define MAX_NODES 262144
#define CHUNK_NODES 64

struct json_chunk {
	struct json_chunk *next;
	size_t used;
	struct json nodes[CHUNK_NODES];
};

struct parser {
	struct json_doc *doc;
	char *p, *end;
};

static struct json *new_node(struct parser *ps, enum json_type type)
{
	struct json_doc *d = ps->doc;
	if (d->count >= MAX_NODES)
		return NULL;
	if (!d->chunks || d->chunks->used == CHUNK_NODES) {
		struct json_chunk *c = malloc(sizeof(*c));
		if (!c)
			return NULL;
		c->next = d->chunks;
		c->used = 0;
		d->chunks = c;
	}
	struct json *n = &d->chunks->nodes[d->chunks->used++];
	memset(n, 0, sizeof(*n));
	n->type = type;
	d->count++;
	return n;
}

static void skip_space(struct parser *ps)
{
	while (ps->p < ps->end && (*ps->p == ' ' || *ps->p == '\t' || *ps->p == '\n' || *ps->p == '\r'))
		ps->p++;
}

static int hex4(struct parser *ps, unsigned *out)
{
	unsigned v = 0;
	if (ps->end - ps->p < 4)
		return -1;
	for (int i = 0; i < 4; i++) {
		char c = *ps->p++;
		if (c >= '0' && c <= '9')
			v = v << 4 | (unsigned)(c - '0');
		else if (c >= 'a' && c <= 'f')
			v = v << 4 | (unsigned)(c - 'a' + 10);
		else if (c >= 'A' && c <= 'F')
			v = v << 4 | (unsigned)(c - 'A' + 10);
		else
			return -1;
	}
	*out = v;
	return 0;
}

static char *put_utf8(char *w, unsigned c)
{
	if (c < 0x80) {
		*w++ = (char)c;
	} else if (c < 0x800) {
		*w++ = (char)(0xc0 | c >> 6);
		*w++ = (char)(0x80 | (c & 0x3f));
	} else if (c < 0x10000) {
		*w++ = (char)(0xe0 | c >> 12);
		*w++ = (char)(0x80 | (c >> 6 & 0x3f));
		*w++ = (char)(0x80 | (c & 0x3f));
	} else {
		*w++ = (char)(0xf0 | c >> 18);
		*w++ = (char)(0x80 | (c >> 12 & 0x3f));
		*w++ = (char)(0x80 | (c >> 6 & 0x3f));
		*w++ = (char)(0x80 | (c & 0x3f));
	}
	return w;
}

/* p is just past the opening quote. The decoded text is never longer than its
 * escaped form, so it is written over it. */
static char *parse_string(struct parser *ps, size_t *len)
{
	char *start = ps->p, *w = ps->p;
	while (ps->p < ps->end) {
		char c = *ps->p++;
		if (c == '"') {
			*w = 0;
			*len = (size_t)(w - start);
			return start;
		}
		if ((unsigned char)c < 0x20)
			return NULL;
		if (c != '\\') {
			*w++ = c;
			continue;
		}
		if (ps->p == ps->end)
			return NULL;
		c = *ps->p++;
		switch (c) {
		case '"': case '\\': case '/': *w++ = c; break;
		case 'b': *w++ = '\b'; break;
		case 'f': *w++ = '\f'; break;
		case 'n': *w++ = '\n'; break;
		case 'r': *w++ = '\r'; break;
		case 't': *w++ = '\t'; break;
		case 'u': {
			unsigned u, lo;
			if (hex4(ps, &u))
				return NULL;
			if (u >= 0xd800 && u < 0xdc00) {
				if (ps->end - ps->p < 6 || ps->p[0] != '\\' || ps->p[1] != 'u')
					return NULL;
				ps->p += 2;
				if (hex4(ps, &lo) || lo < 0xdc00 || lo > 0xdfff)
					return NULL;
				u = 0x10000 + ((u - 0xd800) << 10) + (lo - 0xdc00);
			} else if (u >= 0xdc00 && u < 0xe000) {
				return NULL;
			}
			w = put_utf8(w, u);
			break;
		}
		default:
			return NULL;
		}
	}
	return NULL;
}

static int digits(struct parser *ps)
{
	char *s = ps->p;
	while (ps->p < ps->end && *ps->p >= '0' && *ps->p <= '9')
		ps->p++;
	return ps->p > s;
}

static struct json *parse_number(struct parser *ps)
{
	char *start = ps->p, tmp[64];
	if (*ps->p == '-')
		ps->p++;
	if (ps->p < ps->end && *ps->p == '0')
		ps->p++;
	else if (!digits(ps))
		return NULL;
	if (ps->p < ps->end && *ps->p == '.') {
		ps->p++;
		if (!digits(ps))
			return NULL;
	}
	if (ps->p < ps->end && (*ps->p == 'e' || *ps->p == 'E')) {
		ps->p++;
		if (ps->p < ps->end && (*ps->p == '+' || *ps->p == '-'))
			ps->p++;
		if (!digits(ps))
			return NULL;
	}
	size_t n = (size_t)(ps->p - start);
	if (n >= sizeof(tmp))
		return NULL;
	memcpy(tmp, start, n);
	tmp[n] = 0;
	struct json *v = new_node(ps, JSON_NUMBER);
	if (v)
		v->num = strtod(tmp, NULL);
	return v;
}

static struct json *parse_word(struct parser *ps, const char *word, enum json_type type, double num)
{
	size_t n = strlen(word);
	if ((size_t)(ps->end - ps->p) < n || memcmp(ps->p, word, n))
		return NULL;
	ps->p += n;
	struct json *v = new_node(ps, type);
	if (v)
		v->num = num;
	return v;
}

static struct json *parse_value(struct parser *ps, int depth);

static struct json *parse_container(struct parser *ps, int depth, enum json_type type)
{
	char close = type == JSON_OBJECT ? '}' : ']';
	struct json *c = new_node(ps, type);
	if (!c || depth >= MAX_DEPTH)
		return NULL;
	struct json **tail = &c->child;
	ps->p++;
	skip_space(ps);
	if (ps->p < ps->end && *ps->p == close) {
		ps->p++;
		return c;
	}
	for (;;) {
		char *key = NULL;
		if (type == JSON_OBJECT) {
			size_t len;
			skip_space(ps);
			if (ps->p == ps->end || *ps->p++ != '"' || !(key = parse_string(ps, &len)))
				return NULL;
			skip_space(ps);
			/* A name with a NUL in it would compare equal to a shorter one. */
			if (ps->p == ps->end || *ps->p++ != ':' || strlen(key) != len)
				return NULL;
		}
		struct json *v = parse_value(ps, depth + 1);
		if (!v)
			return NULL;
		v->key = key;
		*tail = v;
		tail = &v->next;
		skip_space(ps);
		if (ps->p == ps->end)
			return NULL;
		char s = *ps->p++;
		if (s == close)
			return c;
		if (s != ',')
			return NULL;
	}
}

static struct json *parse_value(struct parser *ps, int depth)
{
	skip_space(ps);
	if (ps->p == ps->end)
		return NULL;
	switch (*ps->p) {
	case '{': return parse_container(ps, depth, JSON_OBJECT);
	case '[': return parse_container(ps, depth, JSON_ARRAY);
	case 't': return parse_word(ps, "true", JSON_BOOL, 1);
	case 'f': return parse_word(ps, "false", JSON_BOOL, 0);
	case 'n': return parse_word(ps, "null", JSON_NULL, 0);
	case '"': {
		struct json *v = new_node(ps, JSON_STRING);
		ps->p++;
		if (!v || !(v->str = parse_string(ps, &v->len)))
			return NULL;
		return v;
	}
	default:
		return parse_number(ps);
	}
}

int json_parse(struct json_doc *doc, char *buf, size_t len)
{
	struct parser ps = { doc, buf, buf + len };
	memset(doc, 0, sizeof(*doc));
	struct json *root = parse_value(&ps, 0);
	skip_space(&ps);
	if (!root || ps.p != ps.end)
		return -1;
	doc->root = root;
	return 0;
}

void json_free(struct json_doc *doc)
{
	while (doc->chunks) {
		struct json_chunk *c = doc->chunks;
		doc->chunks = c->next;
		free(c);
	}
	doc->root = NULL;
}

struct json *json_get(const struct json *obj, const char *key)
{
	struct json *found = NULL;
	if (obj && obj->type == JSON_OBJECT)
		for (struct json *v = obj->child; v; v = v->next)
			if (!strcmp(v->key, key))
				found = v;
	return found;
}

const char *json_string(const struct json *v)
{
	if (!v || v->type != JSON_STRING || strlen(v->str) != v->len)
		return NULL;
	return v->str;
}

long json_int(const struct json *v, long min, long max, long fallback)
{
	if (!v || v->type != JSON_NUMBER || !(v->num >= (double)min && v->num <= (double)max) ||
	    v->num != floor(v->num))
		return fallback;
	return (long)v->num;
}

int json_true(const struct json *v)
{
	return v && v->type == JSON_BOOL && v->num != 0;
}

size_t json_quote(char *out, size_t cap, const char *s)
{
	size_t n = 0;
	if (cap < 3) {
		if (cap)
			out[0] = 0;
		return 0;
	}
	out[n++] = '"';
	for (; *s && n + 8 < cap; s++) {
		unsigned char c = (unsigned char)*s;
		if (c == '"' || c == '\\') {
			out[n++] = '\\';
			out[n++] = (char)c;
		} else if (c < 0x20) {
			n += (size_t)snprintf(out + n, cap - n, "\\u%04x", c);
		} else {
			out[n++] = (char)c;
		}
	}
	out[n++] = '"';
	out[n] = 0;
	return n;
}
