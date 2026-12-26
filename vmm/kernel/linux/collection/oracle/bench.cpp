/* bench FILE [strip|quiet]: time XNU's own parser on a list, before and after the trim. */
#include <DriverKit/DriverKit.h>
#include <chrono>
extern "C" {
#include "kctrim.h"
}
OSObject *OSUnserializeXML(const char *, OSString **);
static int policy(void *c, enum kc_trim_what w, const char *, size_t, const char *n, size_t l) {
	if (!strcmp((char *)c, "keys")) return w == KC_TRIM_KEY;
	if (w == KC_TRIM_KEY) return 1;
	if (w == KC_TRIM_LIBRARY) return 0;
	if (w == KC_TRIM_KEXT) return !strcmp((char *)c, "drop");
	return n && !(l == 11 && !memcmp(n, "IOPCIDevice", 11)) && !(l == 11 && !memcmp(n, "IOResources", 11));
}
static long count(const std::string &s, const char *w) { long n = 0; for (size_t p = 0; (p = s.find(w, p)) != std::string::npos; p++) n++; return n; }
int main(int c, char **v) {
	FILE *f = fopen(v[1], "rb"); std::string b; char t[65536]; size_t n;
	while ((n = fread(t, 1, sizeof t, f))) b.append(t, n);
	for (int m = 1; m < c; m++) {
		std::string x = b; size_t l = strlen(x.c_str());
		auto a = std::chrono::steady_clock::now();
		if (m > 1) l = kc_trim_prelink_info(&x[0], x.size(), strcmp(v[m], "strip") ? policy : nullptr, v[m]);
		double trim = std::chrono::duration<double>(std::chrono::steady_clock::now() - a).count(), best = 1e9;
		OSString *e = nullptr; OSObject *o = nullptr;
		for (int i = 0; i < 3; i++) {
			a = std::chrono::steady_clock::now(); o = OSUnserializeXML(x.c_str(), &e);
			best = std::min(best, std::chrono::duration<double>(std::chrono::steady_clock::now() - a).count());
			if (o) o->release();
		}
		printf("%-6s %8zu bytes %7ld IDs %7ld IDREFs %5ld personalities  trim %.3f s  parse %.3f s %s\n", m > 1 ? v[m] : "as is", l,
		    count(x, " ID=\""), count(x, " IDREF=\""), count(x, "<key>IOProviderClass<"), trim, best, o ? "" : e ? e->s : "failed");
	}
}
