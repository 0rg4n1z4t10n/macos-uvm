/* diff_fuzz ROUNDS SEED FILE...: whatever kctrim changes, XNU's own parser must have accepted before and accept after,
 * with the same objects apart from what was allowed to go, and nothing kept may miss what it had. */
#include <DriverKit/DriverKit.h>
#include <map>
#include <random>
#include <set>
#include <vector>
extern "C" {
#include "kctrim.h"
}
OSObject *OSUnserializeXML(const char *, OSString **);
static uint32_t salt; static int mode;
static uint32_t h(const char *p, size_t n, uint32_t x) { while (n--) x = (x ^ (unsigned char)*p++) * 16777619u; return x ^ x >> 13; }
static int may(void *, enum kc_trim_what w, const char *b, size_t bl, const char *n, size_t nl) {
	return mode && (h(n ? n : "", n ? nl : 0, h(b, bl, salt + w)) >> 5) % 4 < (unsigned)mode;
}
static std::string dump(OSObject *o) { std::string s; o->dump(s, 0); return s; }
static OSDictionary *D(OSObject *o) { return dynamic_cast<OSDictionary *>(o); }
static std::string S(OSObject *o) { auto *s = dynamic_cast<OSString *>(o); return s ? s->s : ""; }
#define CHECK(x) do { if (!(x)) { printf("BAD %s (line %d), salt %u mode %d\nin:  %s\nout: %s\n", #x, __LINE__, salt, mode, in.c_str(), out.c_str()); abort(); } } while (0)
static const char *const P[] = {"IOKitPersonalities", "IOKitPersonalities_x86_64"}, *const L[] = {"OSBundleLibraries", "OSBundleLibraries_x86_64"};
static bool same_but_wait(OSObject *was, OSObject *now) {
	if (dump(was) == dump(now)) return true;
	OSDictionary *x = D(was), *y = D(now);
	if (!x || !y || y->n + 1 != x->n || y->getObject("IOResourceMatch") || S(x->getObject("IOResourceMatch")) != "IOBSD") return false;
	for (int i = 0; i < y->n; i++) { OSObject *o = x->getObject(y->e[i].k->s); if (!o || dump(o) != dump(y->e[i].v)) return false; }
	return true;
}
static void compare(const std::string &in, const std::string &out) {
	OSString *e = nullptr; OSObject *a = OSUnserializeXML(in.c_str(), &e); if (!a) printf("%s\n", e ? e->s : "?"); CHECK(a);
	OSObject *b = OSUnserializeXML(out.c_str(), &e); CHECK(b);
	if (!mode) { CHECK(dump(a) == dump(b)); a->release(); b->release(); return; }
	OSDictionary *x = D(a), *y = D(b); CHECK(x && y && x->n == y->n);
	for (int i = 0; i < x->n; i++) if (strcmp(x->e[i].k->s, "_PrelinkInfoDictionary")) CHECK(dump(x->e[i].v) == dump(y->getObject(x->e[i].k->s)));
	auto *u = dynamic_cast<OSArray *>(x->getObject("_PrelinkInfoDictionary")), *v = dynamic_cast<OSArray *>(y->getObject("_PrelinkInfoDictionary")); CHECK(u && v);
	std::set<std::string> had, has; int j = 0;
	for (int i = 0; i < u->n; i++) had.insert(S(D(u->a[i])->getObject("CFBundleIdentifier")));
	for (int i = 0; i < v->n; i++) has.insert(S(D(v->a[i])->getObject("CFBundleIdentifier")));
	for (int i = 0; i < u->n; i++) {
		OSDictionary *k = D(u->a[i]), *m = j < v->n ? D(v->a[j]) : nullptr; std::string id = S(k->getObject("CFBundleIdentifier"));
		if (!m || !has.count(id)) { CHECK(!has.count(id)); CHECK(k->getObject("AppleSecurityExtension") != kOSBooleanTrue && k->getObject("OSKernelResource") != kOSBooleanTrue); continue; }
		CHECK(S(m->getObject("CFBundleIdentifier")) == id); j++;
		int kept = 0;
		for (int q = 0; q < k->n; q++) {
			const char *name = k->e[q].k->s; OSObject *now = m->getObject(name); bool pers = !strcmp(name, P[0]) || !strcmp(name, P[1]);
			if (!now) { CHECK(pers || (strncmp(name, "OS", 2) && strncmp(name, "IO", 2) && strncmp(name, "Apple", 5) && *name != '_' && strcmp(name, "CFBundleVersion") && strcmp(name, "CFBundleExecutable"))); continue; }
			kept++;
			if (!pers || !D(now)) { CHECK(dump(now) == dump(k->e[q].v)); continue; }
			OSDictionary *pn = D(now), *po = D(k->e[q].v);
			for (int r = 0; r < pn->n; r++) {
				OSObject *was = po->getObject(pn->e[r].k->s); CHECK(was); CHECK(same_but_wait(was, pn->e[r].v));
				if (OSDictionary *one = D(pn->e[r].v)) for (const char *w : {"CFBundleIdentifier", "CFBundleIdentifierKernel"}) {
					std::string t = S(one->getObject(w)); CHECK(!had.count(t) || has.count(t));
				}
			}
		}
		CHECK(kept == m->n);
		for (const char *l : L) if (OSDictionary *d = D(m->getObject(l))) for (int r = 0; r < d->n; r++) CHECK(!had.count(d->e[r].k->s) || has.count(d->e[r].k->s));
	}
	CHECK(j == v->n);
	a->release(); b->release();
}
int main(int c, char **v) {
	long rounds = atol(v[1]), changed = 0, accepted = 0, total = 0; std::mt19937 r(atoi(v[2])); std::vector<std::string> seeds;
	for (int i = 3; i < c; i++) { FILE *f = fopen(v[i], "rb"); std::string b; char t[65536]; size_t n; while ((n = fread(t, 1, sizeof t, f))) b.append(t, n); fclose(f); seeds.push_back(b.c_str()); }
	std::vector<std::vector<std::pair<size_t, size_t>>> toks;
	for (auto &s : seeds) { toks.emplace_back(); for (size_t p = 0, e; (p = s.find('<', p)) != std::string::npos; p = e) { e = s.find('<', p + 1); if (e == std::string::npos) e = s.size(); toks.back().push_back({p, e - p}); } }
	for (long i = 0; i < rounds; i++) {
		size_t w = r() % seeds.size(); std::string in = seeds[w]; auto &tk = toks[w];
		for (int n = r() % 4; n > 0; n--) {
			auto x = tk[r() % tk.size()], y = tk[r() % tk.size()];
			if (x.first + x.second > in.size() || y.first + y.second > in.size()) continue;
			std::string from = in.substr(x.first, x.second);
			switch (r() % 6) {
			case 0: in.replace(y.first, y.second, from); break;
			case 1: in.insert(y.first, from); break;
			case 2: in.erase(y.first, y.second); break;
			case 3: in[r() % in.size()] = "<>/\"= &aID01279"[r() % 15]; break;
			case 4: { size_t p = in.find("ID=\"", y.first); if (p != std::string::npos) { size_t q = in.find('"', p + 4); in.replace(p + 4, q - p - 4, std::to_string(r() % 60)); } break; }
			case 5: { size_t p = in.find("<string>", y.first); if (p != std::string::npos) { size_t q = in.find("</string>", p); if (q != std::string::npos) in.replace(p, q + 9 - p, "<string IDREF=\"" + std::to_string(r() % 40) + "\"/>"); } break; }
			}
		}
		salt = r(); mode = r() % 5; std::string out(in.c_str(), in.size() + 1); size_t n = kc_trim_prelink_info(&out[0], out.size(), mode ? may : nullptr, nullptr);
		total++; out.resize(n);
		if (out == in) continue;
		changed++; compare(in, out);
	}
	for (auto &s : seeds) { salt = 1; mode = 0; std::string o(s.c_str(), s.size() + 1); size_t n = kc_trim_prelink_info(&o[0], o.size(), nullptr, nullptr); accepted += n <= s.size(); }
	printf("%ld inputs, %ld changed, all agree\n", total, changed);
}
