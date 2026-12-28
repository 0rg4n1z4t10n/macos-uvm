/* smc-keys with a made-up Mac on Linux: MAC=both, none (no such keys), first (only OSK0), hidden (read without a description, asked for 16 bytes only), half and empty (such an answer isn't all there), closed (can't be opened) or missing (no service AppleSMC). */
#include <stdlib.h>
#include <string.h>

#include "smc-keys.c"

static const char *mac;
static int next;
static uint32_t asked;

void *IOServiceMatching(const char *name) { return strcmp(name, "AppleSMC") ? NULL : &next; }
kern_return_t IOServiceGetMatchingServices(mach_port_t p, void *m, io_object_t *i) { (void)p, (void)m; mac = getenv("MAC"); *i = strcmp(mac, "missing") ? 1 : 2; next = 0; return 0; }
kern_return_t IORegistryCreateIterator(mach_port_t p, const char *n, uint32_t o, io_object_t *i) { (void)p, (void)n, (void)o; *i = 3; next = 0; return 0; }
io_object_t IOIteratorNext(io_object_t i) { return i == 2 || next == 2 ? 0 : (io_object_t)(10 * i + ++next); }
kern_return_t IOObjectGetClass(io_object_t o, char name[128]) { strcpy(name, o < 30 ? "AppleSMCKeysEndpoint" : o == 31 ? "SomethingElse" : "AppleOtherSMC"); return 0; }
kern_return_t IOObjectRelease(io_object_t o) { (void)o; return 0; }
kern_return_t IOServiceOpen(io_object_t s, task_port_t t, uint32_t n, io_object_t *c) { (void)t, (void)n; *c = 5; return s == 11 || !strcmp(mac, "closed") ? (int)0xe00002c2 : 0; }
kern_return_t IOServiceClose(io_object_t c) { (void)c; return 0; }
kern_return_t
IOConnectCallStructMethod(mach_port_t c, uint32_t selector, const void *in, size_t in_size, void *out, size_t *out_size)
{
	const struct smc *q = in;
	struct smc *a = out;

	if (c != 5 || selector != 2 || in_size != 80 || *out_size != 80)
		abort();
	memset(a, 0, sizeof(*a));
	if (q->key == 0x234b4559) {
		if (q->command == 9)
			a->size = 4;
		else
			a->bytes[2] = 1, a->bytes[3] = 2;
		return (0);
	}
	if (q->command == 8) {
		a->key = q->index == 7 && !strcmp(mac, "both") ? 0x4f534b30 : q->index == 9 ? 0x4f534c30 : 0x41424344;
		a->result = q->index > 200 ? 0x84 : 0;
		return (0);
	}
	if (q->key == 0x5a51395a) {
		a->result = 0x84;
		return (0);
	}
	int hidden = !strcmp(mac, "hidden"), half = !strcmp(mac, "half"), empty = !strcmp(mac, "empty");
	if (hidden || half || empty) {
		if (q->command != 5 || (hidden && q->size != 16))
			a->result = 0x84;
		else if (!empty)
			memset(a->bytes, (q->key & 255) == '1' ? 'K' : 'k', half ? 16 : 32);
		a->size = a->result ? 0 : 32;
	} else if (!strcmp(mac, "none") || (!strcmp(mac, "first") && (q->key & 255) == '1'))
		a->result = 0x84;
	else if (q->command == 9)
		a->size = 32, asked = q->key;
	else if (q->command == 5 && q->size == 32 && asked == q->key)
		memset(a->bytes, (q->key & 255) == '1' ? 'K' : 'k', 32);
	else
		abort();
	return (0);
}
