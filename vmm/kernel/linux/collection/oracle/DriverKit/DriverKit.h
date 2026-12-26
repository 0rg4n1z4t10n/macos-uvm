/* Just enough of libkern's containers for XNU's own XML parser, with the same way of searching:
 * OSDictionary without kSort is a linear scan (OSDictionary.cpp:374), OSSymbol a chained hash of
 * 4096 buckets that cannot grow while the boot thread parses (OSSymbol.cpp:71, :265). */
#pragma once
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <string>
#define __unused __attribute__((unused))
struct OSObject {
	int refs = 1;
	virtual ~OSObject() {}
	virtual void dump(std::string &o, int depth) const = 0;
	void retain() { refs++; }
	void release() { if (--refs == 0) delete this; }
	int getRetainCount() const { return refs; }
};
struct OSString : OSObject {
	char *s; size_t n;
	OSString(const char *c) { n = strlen(c); s = (char *)malloc(n + 1); memcpy(s, c, n + 1); }
	~OSString() { free(s); }
	static OSString *withCString(const char *c) { return new OSString(c); }
	void dump(std::string &o, int) const override { o += "S"; o += std::to_string(n); o += ":"; o += s; }
};
struct OSSymbol : OSString {
	OSSymbol *link; unsigned h;
	OSSymbol(const char *c, unsigned hh) : OSString(c), h(hh) {}
	static OSSymbol *table[4096];
	~OSSymbol() { OSSymbol **p = &table[h % 4096]; while (*p != this) p = &(*p)->link; *p = link; }
	static unsigned hash(const char *c) { unsigned x = 5381; while (*c) x = (x << 5) + x + (unsigned char)*c++; x ^= x >> 15; x *= 0x2c1b3c6d; x ^= x >> 12; return x; }
	static OSSymbol *find(const char *c, unsigned x) {
		size_t l = strlen(c);
		for (OSSymbol *y = table[x % 4096]; y; y = y->link) if (y->n == l && !memcmp(y->s, c, l)) return y;
		return nullptr;
	}
	static const OSSymbol *withCString(const char *c) {
		unsigned x = hash(c); OSSymbol *y = find(c, x);
		if (y) { y->retain(); return y; }
		y = new OSSymbol(c, x); y->link = table[x % 4096]; table[x % 4096] = y; return y;
	}
};
struct OSNumber : OSObject {
	unsigned long long v; int size;
	static OSNumber *withNumber(unsigned long long v, int s) { auto *x = new OSNumber; x->v = v; x->size = s; return x; }
	void dump(std::string &o, int) const override { o += "N" + std::to_string(v) + "/" + std::to_string(size); }
};
struct OSBooleanT : OSObject { bool b; OSBooleanT(bool x) : b(x) {} void dump(std::string &o, int) const override { o += b ? "T" : "F"; } };
extern OSBooleanT *const kOSBooleanTrue, *const kOSBooleanFalse;
struct OSData : OSObject {
	std::string d;
	static OSData *withBytes(const void *p, unsigned n) { auto *x = new OSData; if (p) x->d.assign((const char *)p, n); return x; }
	static OSData *withCapacity(unsigned) { return new OSData; }
	void dump(std::string &o, int) const override { o += "D"; char b[4]; for (unsigned char c : d) { snprintf(b, 4, "%02x", c); o += b; } }
};
#define SHARED(o) if (depth > 200) { o += "deep"; return; }
struct OSArray : OSObject {
	OSObject **a = nullptr; int n = 0, cap = 0;
	static OSArray *withCapacity(int) { return new OSArray; }
	~OSArray() { for (int i = 0; i < n; i++) a[i]->release(); free(a); }
	void setObject(OSObject *o) { if (!o) return; if (n == cap) a = (OSObject **)realloc(a, (cap = cap * 2 + 4) * sizeof(*a)); o->retain(); a[n++] = o; }
	int getCapacity() const { return cap; }
	void dump(std::string &o, int depth) const override { SHARED(o) o += "("; for (int i = 0; i < n; i++) { a[i]->dump(o, depth + 1); o += ","; } o += ")"; }
};
struct OSDictionary : OSObject {
	struct entry { const OSSymbol *k; OSObject *v; } *e = nullptr;
	int n = 0, cap = 0;
	static OSDictionary *withCapacity(int) { return new OSDictionary; }
	~OSDictionary() { for (int i = 0; i < n; i++) { const_cast<OSSymbol *>(e[i].k)->release(); e[i].v->release(); } free(e); }
	void setObject(const OSSymbol *k, OSObject *v) {
		int i;
		for (i = 0; i < n && e[i].k != k; i++) {}
		v->retain();
		if (i < n) { e[i].v->release(); e[i].v = v; return; }
		if (n == cap) e = (entry *)realloc(e, (cap = cap * 2 + 16) * sizeof(*e));
		const_cast<OSSymbol *>(k)->retain(); e[n++] = {k, v};
	}
	void setObject(const char *k, OSObject *v) { const OSSymbol *s = OSSymbol::withCString(k); setObject(s, v); const_cast<OSSymbol *>(s)->release(); }
	OSObject *getObject(const char *k) const {
		const OSSymbol *s = OSSymbol::find(k, OSSymbol::hash(k));
		if (!s) return nullptr;
		for (int i = 0; i < n; i++) if (e[i].k == s) return e[i].v;
		return nullptr;
	}
	void dump(std::string &o, int depth) const override { SHARED(o) o += "{"; for (int i = 0; i < n; i++) { e[i].k->dump(o, 0); o += "="; e[i].v->dump(o, depth + 1); o += ";"; } o += "}"; }
};
