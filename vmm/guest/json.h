#ifndef UVM_JSON_H
#define UVM_JSON_H

#include <stddef.h>

enum json_type { JSON_NULL, JSON_BOOL, JSON_NUMBER, JSON_STRING, JSON_ARRAY, JSON_OBJECT };

struct json {
	enum json_type type;
	double num;		/* number, or 0/1 for a bool */
	char *str;		/* string value, NUL-terminated */
	size_t len;		/* its length; differs from strlen() if it holds a NUL */
	char *key;		/* name of this member, when the parent is an object */
	struct json *child;	/* first element or member */
	struct json *next;
};

struct json_doc {
	struct json *root;
	struct json_chunk *chunks;
	size_t count;
};

/* Decodes strings in place: buf must be writable, have a spare byte at
 * buf[len], and outlive the document. Returns 0, or -1 if it isn't valid JSON
 * or is unreasonably deep or large. json_free is safe after either. */
int json_parse(struct json_doc *doc, char *buf, size_t len);
void json_free(struct json_doc *doc);

/* The last member with this name, as most decoders do; NULL if absent. */
struct json *json_get(const struct json *obj, const char *key);
/* A string without embedded NULs, or NULL. */
const char *json_string(const struct json *v);
/* An integer within [min, max], or fallback. */
long json_int(const struct json *v, long min, long max, long fallback);
int json_true(const struct json *v);

/* Writes s as a quoted JSON string, cut to fit; returns the length written. */
size_t json_quote(char *out, size_t cap, const char *s);

#endif
